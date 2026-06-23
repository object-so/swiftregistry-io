import Crypto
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

// MARK: - 운영(임시) 구현 — Phase 4가 교체

/// Phase 3 임시 인증기. 제시된 Bearer 평문을 **SHA-256으로 해시**해 `Token.tokenHash`(유일)와 대조하고
/// 만료를 확인한다(평문은 절대 로그/저장하지 않음). 로컬 개발 편의로 `PUBLISH_TOKEN` 환경변수가 설정돼
/// 있으면 그 값과 상수시간 비교로 일치 시 write 신원을 부여한다(운영에선 설정하지 않음).
struct PublishTokenAuthenticator: PublishAuthenticator {
    let db: any Database
    let envToken: String?

    func authenticate(bearer: String) async throws -> PublishIdentity {
        if let identity = Self.envIdentity(bearer: bearer, envToken: envToken) {
            return identity
        }
        let hash = Self.sha256Hex(bearer)
        guard let token = try await Token.query(on: db).filter(\.$tokenHash == hash).first() else {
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
        return PublishIdentity(
            tokenID: try? token.requireID(),
            userID: token.$user.id,
            organizationID: token.$organization.id,
            // actorLabel은 감사용 라벨이며 시크릿을 담아선 안 된다. token.name에 시크릿이 유입되지 않도록
            // 발급 시점에 형식을 검증해야 한다(토큰 발급 엔드포인트 책임 — 추적 이슈로 분리).
            actorLabel: token.name,
            scopes: token.scopes
        )
    }

    /// 개발용 `PUBLISH_TOKEN` 정적 경로. 제시 토큰이 env 값과 **상수시간** 일치하면 write 신원을, 아니면
    /// nil(envToken 미설정이면 항상 nil — 비활성). DB를 건드리지 않으므로 단독으로 단위 테스트할 수 있다.
    static func envIdentity(bearer: String, envToken: String?) -> PublishIdentity? {
        // 빈 envToken은 비활성으로 간주한다(빈 Bearer가 우연히 일치해 write로 인증되는 것을 차단 —
        // configurePublishAuth도 빈 값을 nil로 매핑하지만, 이 정적 경로 자체도 self-safe해야 한다).
        guard let envToken, !envToken.isEmpty, constantTimeEquals(bearer, envToken) else { return nil }
        return PublishIdentity(actorLabel: "env:PUBLISH_TOKEN", scopes: [.read, .write])
    }

    static func sha256Hex(_ plaintext: String) -> String {
        SHA256.hash(data: Data(plaintext.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 타이밍 공격을 막는 상수시간 바이트 비교. 내용은 노출하지 않으며 **길이만** 노출한다(의도적 — 표준
    /// crypto 라이브러리도 동일하며, Bearer 토큰 패딩은 비표준이라 길이 누출은 허용 가능).
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8), rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for index in lhs.indices { diff |= lhs[index] ^ rhs[index] }
        return diff == 0
    }
}

/// publish 인증을 구성한다(`req.publishAuthenticator` 팩토리 등록). `PUBLISH_TOKEN`(dev)이 있으면 함께
/// 활성화한다. 운영은 DB 토큰만 사용한다.
func configurePublishAuth(_ app: Application) {
    let envToken = Environment.get("PUBLISH_TOKEN").flatMap { $0.isEmpty ? nil : $0 }
    app.publishAuthenticatorFactory = { request in
        PublishTokenAuthenticator(db: request.db, envToken: envToken)
    }
    if envToken != nil {
        app.logger.notice("publish 인증 구성: DB 토큰 + PUBLISH_TOKEN(dev) 활성.")
    } else {
        app.logger.notice("publish 인증 구성: DB 토큰.")
    }
}
