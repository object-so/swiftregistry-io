import Foundation
import Vapor
import RegistryCore

/// 계정 가입/로그인/로그아웃과 대시보드 세션(`/api/auth/*`). SwiftPM 레지스트리(SE-0292)가 아닌 관리 API이므로
/// 앱 루트에 등록한다. 세션은 ``Session`` 모델(해시 저장) + HttpOnly 쿠키로, 로그인만 세션을 발급한다.
///
/// 보안 불변식: **계정 열거 불가** — 로그인은 사용자 부재/오류/NULL 해시를 동일 401(+타이밍)으로, signup은 신규/
/// 중복을 동일 202(쿠키·데이터 없음)로 응답한다. CSRF는 SameSite=Lax + 상태변경 라우트의 ``requireJSON``(415)로
/// 완화한다(JSON만 허용 → 단순 form 기반 CSRF 차단). 비밀번호·평문 토큰·해시는 절대 로그에 남기지 않는다.
struct AuthController: RouteCollection {
    /// 사용자 부재/NULL 해시일 때도 항상 1회 bcrypt verify를 돌려 타이밍을 균질화하기 위한 더미 해시(운영 cost로 선계산).
    private static let dummyHash: String = (try? Bcrypt.hash("swiftregistry-login-timing-equalizer-v1", cost: 12)) ?? ""

    func boot(routes: any RoutesBuilder) throws {
        let auth = routes.grouped("api", "auth")
        try routes.register(collection: AccountRecoveryController())
        try routes.register(collection: AccountController())
        try routes.register(collection: InvitationController())
        try routes.register(collection: PasskeyController())
        try routes.register(collection: SSOController())
        try routes.register(collection: SocialLoginController())
        try routes.register(collection: AccountCredentialController())
        try routes.register(collection: AccountPasskeyProofController())
        try routes.register(collection: AccountPasskeyRegistrationController())
        try routes.register(collection: AccountSocialProofController())
        try routes.register(collection: AccountSocialLinkController())
        try routes.register(collection: AccountSSOProofController())
        auth.get("csrf", use: csrf)
        let protected = auth.grouped(DashboardCSRFGuard())
        protected.post("signup", use: signup)
        protected.post("login", use: login)
        protected.grouped(AccountSecurityBoundary()).post("login", "totp", use: AccountController().loginTOTP)
        protected.post("logout", use: logout)
        // /me만 세션 인증을 요구한다(signup/login/logout은 세션을 만들거나 지운다).
        auth.grouped(SessionGuard()).get("me", use: me)
    }

    func csrf(_ req: Request) throws -> Response {
        guard let hasher = req.application.tokenHasher else { throw RegistryAbort(.serviceUnavailable(instance: req.url.path)) }
        let production = req.application.environment == .production
        let name = DashboardCSRF.cookieName(production: production)
        let session = req.cookies[SessionCookie.name]?.string ?? ""
        let existing = req.cookies[name]?.string
        let token = existing.flatMap { hasher.verifiesCSRFToken($0, sessionToken: session) ? $0 : nil }
            ?? DashboardCSRF.token(hasher: hasher, session: session)
        let response = Response(status: .ok)
        try response.content.encode(CSRFTokenResponse(token: token))
        response.cookies[name] = DashboardCSRF.cookie(token: token, production: production)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: .vary, value: "Cookie")
        return response
    }

    // MARK: - POST /api/auth/signup — 항상 202(계정 존재 oracle 없음)

    func signup(_ req: Request) async throws -> Response {
        let path = req.url.path
        guard Self.signupEnabled(production: req.application.environment == .production,
                                 setting: Environment.get("SIGNUP_ENABLED")) else {
            throw RegistryAbort(.forbidden(detail: "현재 신규 가입을 받지 않습니다.", instance: path))
        }
        try Self.requireJSON(req)
        let body: SignupRequest
        do { body = try req.content.decode(SignupRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }

        guard let directory = req.userDirectory else {
            req.logger.error("사용자 디렉터리가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        guard let pwHasher = req.passwordHasher else {
            req.logger.error("비밀번호 해셔가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let email = EmailNormalization.normalize(body.email)
        guard EmailNormalization.isValid(email) else {
            throw RegistryAbort(.unprocessableEntity(detail: "이메일 형식이 올바르지 않습니다.", instance: path))
        }
        guard PasswordPolicy.isAcceptable(body.password) else {
            throw RegistryAbort(.unprocessableEntity(
                detail: "비밀번호는 최소 12자이며 너무 흔한 값은 사용할 수 없습니다.", instance: path))
        }
        let name = Self.resolveName(body.name, email: email)

        let hash = try await pwHasher.hash(body.password)
        do {
            // 중복 이메일은 directory가 false로 흡수(열거 방지). 다른 오류만 500.
            _ = try await directory.create(email: email, name: name, passwordHash: hash)
        } catch {
            req.logger.error("signup 영속 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        // 신규/중복 무관 **동일한 202**(쿠키·사용자 데이터 없음) — 로그인이 유일한 세션 발급 경로.
        let response = Response(status: .accepted)
        try response.content.encode(AuthMessageResponse(message: "가입 요청이 접수되었습니다."))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }

    // MARK: - POST /api/auth/login — 세션 발급(열거 방지)

    func login(_ req: Request) async throws -> Response {
        let path = req.url.path
        try Self.requireJSON(req)
        let body: LoginRequest
        do { body = try req.content.decode(LoginRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }

        guard let hasher = req.application.tokenHasher else {
            throw RegistryAbort(.serviceUnavailable(
                detail: "세션 발급이 구성되지 않았습니다(TOKEN_HASH_PEPPER 미설정).", instance: path))
        }
        guard let directory = req.userDirectory, let store = req.sessionStore, let pwHasher = req.passwordHasher else {
            req.logger.error("auth 구성이 누락되었습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let email = EmailNormalization.normalize(body.email)
        let user = try await directory.findByEmail(email)
        // 사용자 부재/NULL 해시여도 **항상** verify를 돌려 타이밍을 균질화한다(계정 열거 방지).
        let storedHash = user?.passwordHash ?? Self.dummyHash
        let ok = (try? await pwHasher.verify(body.password, against: storedHash)) ?? false
        guard let user, user.passwordHash != nil, ok else {
            // 미존재/오류/NULL을 구분하지 않는 동일 401. 시도 email은 **subject로만** 남기고 **actor에는 귀속하지
            // 않는다**(actorLabel/ID nil) — 인증된 사용자가 없으므로, 임의 email로 로그인 시도해 그 계정에 감사 행을
            // 위조하는 것을 막는다(brute-force 탐지는 subject+IP로 충분). 비밀번호는 절대 기록하지 않는다.
            try await Self.recordFailedLogin(req, email: email)
            throw RegistryAbort(.unauthorized(detail: "이메일 또는 비밀번호가 올바르지 않습니다.", instance: path))
        }

        // 세션 발급(평문은 쿠키에만, 저장은 해시만). 로그인마다 새 CSPRNG 토큰 → 세션 고정 공격 불가.
        let generated = hasher.generate()
        let expires = Date().addingTimeInterval(SessionCookie.ttl)
        let actor: AuthenticatedActor
        do {
            let record = NewSessionRecord(userID: user.id, tokenHash: generated.hash, expiresAt: expires)
            if let security = req.accountSecurity {
                switch try await security.passwordLogin(userID: user.id, expectedHash: storedHash, session: record) {
                case let .pending(token):
                    let response = Response(status: .accepted)
                    try response.content.encode(TwoFactorRequired(requiresTOTP: true))
                    response.cookies["swr_2fa"] = AccountController.pendingCookie(token, secure: req.application.environment == .production)
                    response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
                    return response
                case let .session(value): actor = value
                }
            } else {
                actor = try await store.createForLogin(record, expectedPasswordHash: storedHash)
            }
        } catch let error as RegistryAbort {
            throw error
        } catch SessionStoreError.credentialsChanged {
            try await Self.recordFailedLogin(req, email: email)
            throw RegistryAbort(.unauthorized(detail: "이메일 또는 비밀번호가 올바르지 않습니다.", instance: path))
        } catch {
            req.logger.error("세션 생성 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        return try Self.sessionResponse(req, actor: actor, token: generated.plaintext, expires: expires)
    }

    static func sessionResponse(_ req: Request, actor: AuthenticatedActor, token: String, expires: Date) throws -> Response {
        guard let hasher = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        let response = Response(status: .ok)
        try response.content.encode(Self.meResponse(actor))
        response.cookies[SessionCookie.name] = SessionCookie.make(
            token: token, expires: expires,
            secure: req.application.environment == .production)
        let production = req.application.environment == .production
        response.cookies[DashboardCSRF.cookieName(production: production)] = DashboardCSRF.cookie(
            token: DashboardCSRF.token(hasher: hasher, session: token), production: production)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.cookies["swr_2fa"] = AccountController.pendingCookie("", secure: production, clear: true)
        return response
    }

    // MARK: - POST /api/auth/logout — 세션 폐기 + 쿠키 제거(멱등)

    /// signup/login과 달리 ``requireJSON``을 강제하지 않는다: 로그아웃은 본문이 없고 **세션 폐기만** 하는 멱등
    /// 동작이라 강제 로그아웃 CSRF의 영향이 미미하며, 그마저 SameSite=Lax 쿠키가 교차 사이트 POST에 쿠키를
    /// 싣지 않아 차단한다. 클라이언트(대시보드)가 Content-Type 없이도 로그아웃할 수 있게 단순화한다.
    func logout(_ req: Request) async throws -> Response {
        // best-effort 폐기(쿠키·해셔·스토어가 있을 때). 어느 경우든 쿠키를 지우고 204.
        if let token = req.cookies[SessionCookie.name]?.string, !token.isEmpty,
           let hasher = req.application.tokenHasher, let store = req.sessionStore {
            try? await store.revoke(tokenHash: hasher.hash(token))
        }
        let response = Response(status: .noContent)
        response.cookies[SessionCookie.name] = SessionCookie.cleared(secure: req.application.environment == .production)
        let production = req.application.environment == .production
        response.cookies["swr_2fa"] = AccountController.pendingCookie("", secure: production, clear: true)
        response.cookies["swr_passkey"] = AccountController.pendingCookie("", secure: production, clear: true)
        response.cookies[DashboardCSRF.cookieName(production: production)] = DashboardCSRF.cookie(token: "", production: production, clear: true)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }

    // MARK: - GET /api/auth/me — 현재 사용자 + 멤버십(SessionGuard 통과 후)

    func me(_ req: Request) async throws -> Response {
        guard let actor = req.authenticatedActor else {
            throw RegistryAbort(.unauthorized(detail: "로그인이 필요합니다.", instance: req.url.path))
        }
        let response = Response(status: .ok)
        try response.content.encode(Self.meResponse(actor))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }

    // MARK: - Helpers

    private static func recordFailedLogin(_ req: Request, email: String) async throws {
        let path = req.url.path
        guard let audit = req.auditLog as? any RequiredAuditLogging else {
            throw RegistryAbort(.internalServerError(instance: path))
        }
        do {
            try await audit.persist(AuditRecord(action: "auth.login.failed", subject: Self.loginAuditSubject(email),
                                                detail: "invalid credentials", ip: AuthGuard.clientIP(req), outcome: .denied))
        } catch {
            throw RegistryAbort(.internalServerError(instance: path))
        }
    }


    /// 운영은 `SIGNUP_ENABLED=true`일 때만 가입을 연다(미승인 가입 차단, #544). 개발·테스트는 `false`가 아니면 연다.
    static func signupEnabled(production: Bool, setting: String?) -> Bool {
        production ? setting == "true" : setting != "false"
    }

    /// 상태변경 라우트는 `application/json`만 받는다(415 — `req.content.decode` 이전). SameSite=Lax와 함께 단순
    /// form 기반 CSRF를 차단하는 **명시적·테스트되는** 가드다.
    static func requireJSON(_ req: Request) throws {
        guard let contentType = req.headers.contentType,
              contentType.type == "application", contentType.subType == "json" else {
            throw RegistryAbort(.unsupportedMediaType(
                detail: "Content-Type은 application/json이어야 합니다.", instance: req.url.path))
        }
    }

    /// 표시 이름 결정: 제공값을 trim·정제(제어문자/개행 포함 시 폐기)하고 1~100자면 사용, 아니면 이메일 local part.
    static func resolveName(_ provided: String?, email: String) -> String {
        let candidate = (provided ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        let hasForbidden = candidate.unicodeScalars.contains { forbidden.contains($0) }
        if !candidate.isEmpty, !hasForbidden { return String(candidate.prefix(100)) }
        return String(email.split(separator: "@").first ?? Substring(email))
    }

    /// 로그인 감사 subject로 안전한 식별자 — 빈 값(공백뿐인 email의 정규화 결과)은 placeholder로 대체해 실패 로그인이
    /// **반드시 기록되게** 한다(blank subject는 `AuditEvent`가 거부 → best-effort라 조용히 누락되어 brute-force 탐지
    /// 공백을 만든다). 과도한 길이는 캡해 임의 입력이 감사 subject에 그대로 저장되는 것을 막는다.
    static func loginAuditSubject(_ email: String) -> String {
        let value = email.isEmpty ? "(blank)" : email
        return String(value.prefix(254))   // RFC 5321 이메일 최대 길이로 캡.
    }

    static func meResponse(_ actor: AuthenticatedActor) -> MeResponse {
        MeResponse(
            user: MeUser(id: actor.userID, email: actor.email, name: actor.name),
            memberships: actor.memberships.map {
                MeMembership(organizationID: $0.organizationID, slug: $0.slug, name: $0.name, role: $0.role.rawValue)
            }
        )
    }
}

// MARK: - DTOs

struct SignupRequest: Content {
    let email: String
    let password: String
    let name: String?
}

struct LoginRequest: Content {
    let email: String
    let password: String
}

struct CSRFTokenResponse: Content { let token: String }

/// signup의 일반 응답(계정 데이터·쿠키 없음 — 열거 방지).
struct AuthMessageResponse: Content {
    let message: String
}

struct MeResponse: Content {
    let user: MeUser
    let memberships: [MeMembership]
}

struct MeUser: Content {
    let id: UUID
    let email: String
    let name: String
}

struct MeMembership: Content {
    let organizationID: UUID
    let slug: String
    let name: String
    let role: String
}

struct TwoFactorRequired: Content { let requiresTOTP: Bool }
