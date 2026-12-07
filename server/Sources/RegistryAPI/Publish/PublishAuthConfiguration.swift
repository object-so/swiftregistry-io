import Fluent
import Foundation
import RegistryCore
import Vapor

// MARK: - PublishAuthenticator 주입(StorageKey 팩토리 — packageQueryFactory와 동형)

/// `any PublishAuthenticator`를 요청 단위로 공급하는 팩토리. 운영은 요청 DB에 바인딩된
/// ``PublishTokenAuthenticator``를, 테스트는 스텁을 주입한다(CI엔 DB 없음).
struct PublishAuthenticatorFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any PublishAuthenticator
}

extension Application {
    /// 요청 → `any PublishAuthenticator` 팩토리. 미설정이면 ``AuthGuard``가 fail-closed(500).
    var publishAuthenticatorFactory: (@Sendable (Request) -> any PublishAuthenticator)? {
        get { storage[PublishAuthenticatorFactoryKey.self] }
        set { storage[PublishAuthenticatorFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 publish 인증기(미구성이면 nil — AuthGuard가 500).
    var publishAuthenticator: (any PublishAuthenticator)? {
        application.publishAuthenticatorFactory?(self)
    }
}

// MARK: - 운영 구현

/// 운영 토큰 인증기. 제시된 Bearer 평문을 **peppered SHA-256**(``TokenHasher``)으로 해시해 `Token.tokenHash`
/// (유일)와 대조하고 만료·폐기를 확인한다(평문은 절대 로그/저장하지 않음). 인증 성공 시 `last_used_at`/
/// `last_used_ip`를 **throttle**(기본 60초)하여 갱신한다. 로컬 개발 편의로 `PUBLISH_TOKEN` 환경변수가 설정돼
/// 있으면 그 값과 상수시간 비교로 일치 시 write 신원을 부여한다(운영에선 설정하지 않음).
///
/// `hasher`가 nil이면(dev/test에서 `TOKEN_HASH_PEPPER` 미설정) DB 토큰 경로는 **fail-closed**로 비활성된다
/// (env 토큰만 동작). 운영에서는 부팅 시 pepper를 강제하므로 nil이 될 수 없다(``configurePublishAuth``).
struct PublishTokenAuthenticator: PublishAuthenticator {
    let db: any Database
    let hasher: TokenHasher?
    let envToken: String?
    var trustedPublishingEnabled = false

    /// last-used 갱신 throttle 창. 인증마다 row를 쓰지 않도록 직전 기록이 이 창 이내면 건너뛴다(쓰기 증폭 완화).
    static let usageThrottle: TimeInterval = 60

    func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
        if bearer.hasPrefix(TokenHasher.trustedPublishCredentialPrefix) {
            guard trustedPublishingEnabled, let hasher else { throw AuthError.invalidToken }
            let trusted: TrustedPublishCredentials.Authorized
            do { trusted = try await TrustedPublishCredentials(database: db, tokens: hasher).authenticate(bearer) }
            catch TrustedPublishCredentials.Failure.invalidCredential { throw AuthError.invalidToken }
            let org = try await Organization.find(trusted.organizationID, on: db)
            guard let org else { throw AuthError.invalidToken }
            return PublishIdentity(organizationID: trusted.organizationID, trustedPublishingCredentialID: trusted.id,
                actorLabel: "trusted-publishing:\(trusted.id.uuidString)", organizationLabel: org.slug, scopes: [])
        }
        if let identity = Self.envIdentity(bearer: bearer, envToken: envToken) {
            return identity
        }
        // pepper 미설정 → DB 토큰 인증 비활성(fail-closed). enumeration 방지 위해 일반 invalidToken.
        guard let hasher else {
            throw AuthError.invalidToken
        }
        let hash = hasher.hash(bearer)
        if bearer.hasPrefix(TokenHasher.serviceCredentialPrefix) {
            return try await authenticateServiceCredential(bearer: bearer, hash: hash, clientIP: clientIP)
        }
        // 조직(slug)을 함께 적재한다 — 실패 감사의 테넌트 귀속에 organizationLabel이 필요하며, 누락 시
        // ``FluentAuditLog``가 "FK↔라벨" 불변식 때문에 org FK를 떨궈 거부/검증 실패가 테넌트 미귀속으로 남는다.
        guard let token = try await Token.query(on: db).filter(\.$tokenHash == hash)
            .with(\.$organization)
            .first() else {
            throw AuthError.invalidToken
        }
        if let expiresAt = token.expiresAt, expiresAt <= Date() {
            throw AuthError.expired
        }
        // 폐기된 토큰(revoked_at 설정)은 만료와 별개로 즉시 거부한다 — revoked_at 컬럼을 두고도 인증
        // 경로가 무시하면 폐기가 무력화된다(자격증명 enumeration 방지 위해 일반 invalidToken으로 매핑).
        if token.revokedAt != nil {
            throw AuthError.invalidToken
        }
        let identity = PublishIdentity(
            tokenID: try? token.requireID(),
            userID: token.$user.id,
            organizationID: token.$organization.id,
            // actorLabel은 감사용 라벨이며 시크릿을 담아선 안 된다. token.name에 시크릿이 유입되지 않도록
            // 발급 시점에 형식을 검증해야 한다(토큰 발급 엔드포인트 책임 — 추적 이슈로 분리).
            actorLabel: token.name,
            // organizationLabel은 감사 테넌트 귀속용 denormalized slug — 누락 시 실패 감사가 org FK를 잃는다.
            organizationLabel: token.organization?.slug,
            scopes: token.scopes
        )
        // last-used 기록은 **best-effort 텔레메트리** — 실패해도 인증을 깨지 않는다(이미 검증 완료).
        await recordUsage(token, clientIP: clientIP, now: Date())
        return identity
    }

    private func authenticateServiceCredential(bearer: String, hash: String, clientIP: String?) async throws -> PublishIdentity {
        let suffix = bearer.utf8.dropFirst(TokenHasher.serviceCredentialPrefix.utf8.count)
        guard suffix.count == 43, suffix.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              let credential = try await ServiceAccountCredential.query(on: db).filter(\.$tokenHash == hash)
            .with(\.$organization).with(\.$serviceAccount).first() else { throw AuthError.invalidToken }
        let now = Date()
        guard credential.revokedAt == nil, credential.serviceAccount.disabledAt == nil,
              credential.serviceAccount.$organization.id == credential.$organization.id,
              credential.createdAt <= now, !credential.scopes.isEmpty else { throw AuthError.invalidToken }
        guard credential.expiresAt > now else { throw AuthError.expired }
        let credentialID = try credential.requireID()
        let accountID = credential.$serviceAccount.id
        let identity = PublishIdentity(organizationID: credential.$organization.id,
            serviceAccountID: accountID, serviceCredentialID: credentialID,
            actorLabel: "service-account:\(accountID.uuidString):credential-id:\(credentialID.uuidString)",
            organizationLabel: credential.organization.slug, scopes: credential.scopes)
        if credential.lastUsedAt.map({ now.timeIntervalSince($0) >= Self.usageThrottle }) ?? true {
            credential.lastUsedAt = now
            if let clientIP { credential.lastUsedIP = clientIP }
            do { try await credential.update(on: db) }
            catch { db.logger.debug("서비스 credential 사용 기록 갱신 실패(무시)") }
        }
        return identity
    }

    /// `last_used_at`/`last_used_ip`를 throttle하여 갱신한다. 직전 기록이 ``usageThrottle`` 이내면 in-memory에서
    /// 즉시 건너뛴다(DB 왕복 자체를 피함). 갱신 실패는 삼킨다(텔레메트리이지 인증 경로가 아니다).
    func recordUsage(_ token: Token, clientIP: String?, now: Date) async {
        if let last = token.lastUsedAt, now.timeIntervalSince(last) < Self.usageThrottle {
            return
        }
        token.lastUsedAt = now
        if let clientIP { token.lastUsedIP = clientIP }
        do {
            try await token.update(on: db)
        } catch {
            // 로깅 시에도 토큰/시크릿은 남기지 않는다 — 갱신 실패 사실만 디버그로.
            db.logger.debug("토큰 last-used 갱신 실패(무시): \(String(reflecting: error))")
        }
    }

    /// `PUBLISH_TOKEN`(dev 정적 백도어)을 이 환경에서 허용할지 결정한다 — **운영에서는 항상 무력화**(nil)한다
    /// (fail-closed: read+write를 부여하는 정적 공유 자격증명이 운영 인증 경로에 유입되는 것을 차단). dev/test에선
    /// 설정값을 그대로 통과시킨다. 순수 함수라 DB·Request 없이 단위 테스트할 수 있다.
    static func devEnvToken(_ envToken: String?, environment: Environment) -> String? {
        environment == .production ? nil : envToken
    }

    /// 개발용 `PUBLISH_TOKEN` 정적 경로. 제시 토큰이 env 값과 **상수시간** 일치하면 write 신원을, 아니면
    /// nil(envToken 미설정이면 항상 nil — 비활성). DB를 건드리지 않으므로 단독으로 단위 테스트할 수 있다.
    static func envIdentity(bearer: String, envToken: String?) -> PublishIdentity? {
        // 빈 envToken은 비활성으로 간주한다(빈 Bearer가 우연히 일치해 write로 인증되는 것을 차단 —
        // configurePublishAuth도 빈 값을 nil로 매핑하지만, 이 정적 경로 자체도 self-safe해야 한다).
        // 상수시간 비교는 ``TokenHasher``의 공용 구현을 재사용한다(중복 제거).
        guard let envToken, !envToken.isEmpty, TokenHasher.constantTimeEquals(bearer, envToken) else { return nil }
        return PublishIdentity(actorLabel: "env:PUBLISH_TOKEN", scopes: [.read, .write])
    }
}

/// ``configurePublishAuth`` 구성 실패 사유.
enum PublishAuthConfigurationError: Error, CustomStringConvertible {
    /// 운영에서 `TOKEN_HASH_PEPPER`가 설정되지 않음 — pepper 없는 토큰 해시는 금지(fail-closed, 부팅 중단).
    case missingPepper

    var description: String {
        "TOKEN_HASH_PEPPER가 설정되지 않았습니다 — 운영에서 DB 토큰 인증에는 pepper가 필수입니다(fail-closed)."
    }
}

/// publish 인증을 구성한다(`req.publishAuthenticator` 팩토리 등록). `TOKEN_HASH_PEPPER`로 ``TokenHasher``를
/// 만들어 주입한다. 운영에서 pepper가 없으면 **부팅을 중단**한다(fail-closed). dev/test에서 pepper가 없으면
/// 경고 후 DB 토큰 경로를 비활성한다(env 토큰만 동작). `PUBLISH_TOKEN`(dev)이 있으면 함께 활성화한다.
/// - Throws: 운영인데 pepper가 없으면 ``PublishAuthConfigurationError/missingPepper``.
func configurePublishAuth(_ app: Application) throws {
    try configurePublishAuth(
        app,
        pepper: try secretEnv("TOKEN_HASH_PEPPER"),
        envToken: Environment.get("PUBLISH_TOKEN").flatMap { $0.isEmpty ? nil : $0 }
    )
}

/// 위 함수의 **테스트 가능한 코어** — 환경변수 대신 `pepper`/`envToken`을 명시적으로 받는다(전역 env 변이 없이
/// fail-closed 분기를 결정적으로 검증). 운영 부팅 경로는 위 래퍼가 env에서 값을 읽어 이 함수를 호출한다.
func configurePublishAuth(_ app: Application, pepper: String?, envToken: String?) throws {
    let hasher: TokenHasher?
    if let pepper {
        hasher = try TokenHasher(pepper: pepper)
    } else if app.environment == .production {
        throw PublishAuthConfigurationError.missingPepper
    } else {
        hasher = nil
        app.logger.warning("TOKEN_HASH_PEPPER 미설정 — DB 토큰 인증 비활성(dev/test 전용). 운영 부팅은 실패합니다.")
    }

    // 발급용 해셔를 같은 인스턴스로 노출한다(발급 토큰 해시 == 인증 시점 해시). nil이면 토큰 발급도 비활성(503).
    app.tokenHasher = hasher

    // PUBLISH_TOKEN은 **dev 전용** 정적 백도어(read+write 신원). 운영에 실수로 설정되더라도 활성화되지 않도록
    // 무력화한다(fail-closed — 정적 공유 자격증명이 운영 인증 경로에 유입되는 것을 구조적으로 차단).
    let effectiveEnvToken = PublishTokenAuthenticator.devEnvToken(envToken, environment: app.environment)
    if envToken != nil, effectiveEnvToken == nil {
        app.logger.error("PUBLISH_TOKEN이 운영 환경에 설정되어 무시합니다(dev 전용 정적 토큰 — 운영에서 비활성).")
    }

    app.publishAuthenticatorFactory = { request in
        PublishTokenAuthenticator(db: request.db, hasher: hasher, envToken: effectiveEnvToken, trustedPublishingEnabled: request.application.trustedPublishingKeys != nil)
    }

    let dbPath = hasher == nil ? "DB 토큰 비활성(pepper 없음)" : "DB 토큰(peppered)"
    if effectiveEnvToken != nil {
        app.logger.notice("publish 인증 구성: \(dbPath) + PUBLISH_TOKEN(dev) 활성.")
    } else {
        app.logger.notice("publish 인증 구성: \(dbPath).")
    }
}
