import Foundation
import Vapor
import RegistryCore

/// API 토큰 발급/조회/폐기 엔드포인트(`/api/tokens`). SwiftPM 레지스트리(SE-0292) 엔드포인트가 아니라 **관리
/// API**이므로 협상 그룹 밖(앱 루트)에 등록한다. 인증은 ``AuthGuard``(Bearer)로, **`org:admin`** 동작을 요구한다
/// (legacy `admin` 토큰은 브리지로 통과). 발급 가능한 스코프는 **발급자 권한 이내**로 제한해 권한 상승을 막는다.
///
/// - Note: 인증 actor는 ``Request/publishIdentity``로 읽는다(현재 인증 신원은 발행 경로와 공유 — 이름은 publish를
///   함의하나 동작은 일반 actor다). #46 세션 도입 시 일반 `AuthenticatedActor`로 추출 예정(추적 이슈).
struct TokenController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        // 토큰 관리는 org-admin 동작. AuthGuard가 Bearer 인증 + scope를 강제하고 actor를 주입한다.
        let tokens = routes.grouped(AuthGuard(require: .orgAdmin)).grouped("api", "tokens")
        tokens.post(use: create)
        tokens.get(use: list)
        tokens.delete(":id", use: revoke)
    }

    // MARK: - POST /api/tokens — 발급(평문 1회 노출, 저장은 해시만)

    func create(_ req: Request) async throws -> Response {
        let path = req.url.path
        guard let identity = req.publishIdentity else {
            req.logger.error("AuthGuard 통과 후 publishIdentity가 없습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        guard let store = req.tokenStore else {
            req.logger.error("토큰 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        // 발급용 해셔는 부팅 시 pepper로 구성된다. 없으면(dev/test pepper 미설정) 발급 비활성 — fail-closed 503.
        guard let hasher = req.application.tokenHasher else {
            throw RegistryAbort(.serviceUnavailable(
                detail: "토큰 발급이 구성되지 않았습니다(TOKEN_HASH_PEPPER 미설정).", instance: path))
        }
        // 조직 스코프 토큰만 발급할 수 있다(테넌트 경계). org-less actor → 403.
        guard let orgID = identity.organizationID else {
            throw RegistryAbort(.forbidden(
                detail: "조직에 속한 토큰만 새 토큰을 발급할 수 있습니다.", instance: path))
        }

        let body: CreateTokenRequest
        do {
            body = try req.content.decode(CreateTokenRequest.self)
        } catch {
            throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path))
        }

        // 이름 검증(#158): 시크릿/제어문자가 audit actorLabel로 유입되지 않도록 발급 시점에 막는다(DB엔 name CHECK 없음).
        guard Self.isValidName(body.name) else {
            throw RegistryAbort(.unprocessableEntity(
                detail: "토큰 이름은 1~100자의 출력 가능한 문자여야 합니다(제어문자·개행 불가).", instance: path))
        }
        // 스코프: canonical(package:*/org:*)만 허용(legacy는 발급 금지 — 인증 경로 호환 전용).
        let requested = try Self.parseCanonicalScopes(body.scopes, path: path)
        // **권한 상승 차단** — 각 요청 스코프를 발급자가 부여 가능해야 한다(scope 계층·legacy 브리지 반영).
        for scope in requested where !Permission.tokenGrants(identity.scopes, scope) {
            throw RegistryAbort(.forbidden(
                detail: "발급자 권한을 벗어난 스코프는 발급할 수 없습니다: '\(scope.rawValue)'.", instance: path))
        }
        // 만료는 미래여야 한다(이미 만료된 토큰 발급 방지).
        let expiresAt: Date?
        if let raw = body.expiresAt {
            guard let parsed = Self.parseISO8601(raw) else {
                throw RegistryAbort(.unprocessableEntity(detail: "expiresAt은 ISO 8601 형식이어야 합니다.", instance: path))
            }
            guard parsed > Date() else {
                throw RegistryAbort(.unprocessableEntity(detail: "expiresAt은 미래여야 합니다.", instance: path))
            }
            expiresAt = parsed
        } else {
            expiresAt = nil
        }

        // 평문+해시 생성(평문은 응답에 1회만, 저장은 해시만). 평문은 절대 로그/저장하지 않는다.
        let generated = hasher.generate()
        let summary: TokenSummary
        do {
            summary = try await store.create(NewTokenRecord(
                organizationID: orgID, name: body.name, tokenHash: generated.hash,
                scopes: requested, expiresAt: expiresAt))
        } catch let error as TokenStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch {
            req.logger.error("토큰 발급 영속 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let dto = CreatedTokenResponse(
            id: summary.id, token: generated.plaintext, name: summary.name,
            scopes: summary.scopes.map(\.rawValue),
            expiresAt: Self.iso8601(summary.expiresAt), createdAt: Self.iso8601(summary.createdAt))
        let response = Response(status: .created)
        try response.content.encode(dto)
        // 평문 토큰을 담은 응답은 절대 캐시하지 않는다(브라우저·중간 캐시에 시크릿 잔존 방지).
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        // 감사: 토큰 발급(평문은 절대 기록하지 않음 — id·scope만). actorLabel은 발급 시 검증된 토큰 이름.
        await req.audit(action: "token.issued", subject: summary.id.uuidString,
                        detail: "scopes=\(summary.scopes.map(\.rawValue).joined(separator: ","))",
                        organizationID: orgID, organizationLabel: identity.organizationLabel,
                        actorUserID: identity.userID, actorLabel: identity.actorLabel)
        return response
    }

    // MARK: - GET /api/tokens — 목록(메타데이터만)

    func list(_ req: Request) async throws -> Response {
        let path = req.url.path
        guard let identity = req.publishIdentity, let orgID = identity.organizationID else {
            throw RegistryAbort(.forbidden(detail: "조직에 속한 토큰만 토큰을 조회할 수 있습니다.", instance: path))
        }
        guard let store = req.tokenStore else {
            req.logger.error("토큰 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        let summaries: [TokenSummary]
        do {
            summaries = try await store.list(organizationID: orgID)
        } catch {
            req.logger.error("토큰 목록 조회 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        let response = Response(status: .ok)
        try response.content.encode(summaries.map(TokenMetadataResponse.init(from:)))
        return response
    }

    // MARK: - DELETE /api/tokens/:id — 폐기(멱등)

    func revoke(_ req: Request) async throws -> Response {
        let path = req.url.path
        guard let identity = req.publishIdentity, let orgID = identity.organizationID else {
            throw RegistryAbort(.forbidden(detail: "조직에 속한 토큰만 토큰을 폐기할 수 있습니다.", instance: path))
        }
        guard let store = req.tokenStore else {
            req.logger.error("토큰 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        guard let id = req.parameters.get("id", as: UUID.self) else {
            throw RegistryAbort(.badRequest(detail: "토큰 id가 UUID 형식이어야 합니다.", instance: path))
        }
        do {
            try await store.revoke(id: id, organizationID: orgID)
        } catch let error as TokenStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch {
            req.logger.error("토큰 폐기 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        // 감사: 토큰 폐기(멱등 — 이미 폐기됐어도 성공 경로로 기록한다).
        await req.audit(action: "token.revoked", subject: id.uuidString,
                        organizationID: orgID, organizationLabel: identity.organizationLabel,
                        actorUserID: identity.userID, actorLabel: identity.actorLabel)
        return Response(status: .noContent)
    }

    // MARK: - Helpers

    /// 토큰 이름 검증: 1~100자, 제어문자/개행 불가(audit actorLabel 오염 방지 — #158).
    /// `.newlines`까지 거부해야 U+2028(LINE SEPARATOR)·U+2029(PARAGRAPH SEPARATOR)·U+0085 등 개행 등가 문자가
    /// 감사 라벨에 줄을 주입하는 것을 막는다(이들은 `controlCharacters`에 포함되지 않는다).
    static func isValidName(_ name: String) -> Bool {
        guard (1...100).contains(name.count) else { return false }
        // 공백만으로 된 이름 금지 — actorLabel은 audit에서 nonBlank로 드롭되어 발행 actor 귀속을 잃는다.
        guard name.contains(where: { !$0.isWhitespace }) else { return false }
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        return !name.unicodeScalars.contains { forbidden.contains($0) }
    }

    /// 요청 스코프를 canonical TokenScope로 파싱한다. 빈 목록·미지 값·legacy(read/write/admin)는 422.
    /// 입력은 **중복 제거**(첫 등장 순서 보존)하고 **개수를 제한**한다(canonical 전체는 5개 — 16 초과는 비정상 입력).
    static func parseCanonicalScopes(_ raw: [String], path: String) throws -> [TokenScope] {
        guard !raw.isEmpty else {
            throw RegistryAbort(.unprocessableEntity(detail: "scopes는 최소 하나 이상이어야 합니다.", instance: path))
        }
        guard raw.count <= 16 else {
            throw RegistryAbort(.unprocessableEntity(detail: "scopes 개수가 너무 많습니다.", instance: path))
        }
        var result: [TokenScope] = []
        for value in raw {
            guard let scope = TokenScope(rawValue: value) else {
                throw RegistryAbort(.unprocessableEntity(detail: "알 수 없는 스코프: '\(value)'.", instance: path))
            }
            // canonical만(`:` 포함). legacy read/write/admin은 발급 금지(인증 경로 호환 전용).
            guard scope.rawValue.contains(":") else {
                throw RegistryAbort(.unprocessableEntity(
                    detail: "발급에는 세분 스코프(package:*/org:*)를 사용하세요(legacy '\(value)' 불가).", instance: path))
            }
            if !result.contains(scope) { result.append(scope) }   // 중복 제거(순서 보존)
        }
        return result
    }

    /// 토큰 스토어 오류 → problem+json.
    static func problem(for error: TokenStoreError, instance: String) -> RegistryProblem {
        switch error {
        case .organizationRequired:
            return .forbidden(detail: "조직에 속한 토큰만 발급할 수 있습니다.", instance: instance)
        case .notFound:
            return .notFound(detail: "토큰을 찾을 수 없습니다.", instance: instance)
        case .hashCollision:
            return .internalServerError(instance: instance)
        }
    }

    /// 날짜 → ISO 8601 문자열(전역 Content date-strategy에 의존하지 않도록 명시 직렬화). 분수초를 포함해
    /// `RegistryResponse`(SE-0292 publishedAt)와 표기를 일치시킨다.
    static func iso8601(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// ISO 8601 문자열 → 날짜. 분수초 유/무를 모두 허용한다(클라이언트가 millisecond 타임스탬프를 보내도 거부하지
    /// 않도록 — 코드베이스 다른 곳이 분수초를 emit한다). 파싱 실패 시 nil.
    static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }
}

// MARK: - DTOs

/// 발급 요청. `scopes`는 canonical raw value(예: "package:publish"). `expiresAt`은 ISO 8601(선택).
struct CreateTokenRequest: Content {
    let name: String
    let scopes: [String]
    let expiresAt: String?
}

/// 발급 응답(201). **`token` 평문은 1회만** 노출되고 어디에도 저장되지 않는다. 해시는 포함하지 않는다.
struct CreatedTokenResponse: Content {
    let id: UUID
    let token: String
    let name: String
    let scopes: [String]
    let expiresAt: String?
    let createdAt: String?
}

/// 토큰 메타데이터(목록/개별). **평문·해시를 절대 포함하지 않는다**(별도 DTO로 누설을 구조적으로 차단).
struct TokenMetadataResponse: Content {
    let id: UUID
    let name: String
    let scopes: [String]
    let lastUsedAt: String?
    let lastUsedIP: String?
    let expiresAt: String?
    let revoked: Bool
    let revokedAt: String?
    let createdAt: String?

    init(from summary: TokenSummary) {
        self.id = summary.id
        self.name = summary.name
        self.scopes = summary.scopes.map(\.rawValue)
        self.lastUsedAt = TokenController.iso8601(summary.lastUsedAt)
        self.lastUsedIP = summary.lastUsedIP
        self.expiresAt = TokenController.iso8601(summary.expiresAt)
        self.revoked = summary.revokedAt != nil
        self.revokedAt = TokenController.iso8601(summary.revokedAt)
        self.createdAt = TokenController.iso8601(summary.createdAt)
    }
}
