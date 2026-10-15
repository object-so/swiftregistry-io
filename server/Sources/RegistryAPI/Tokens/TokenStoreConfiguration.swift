import Vapor

// MARK: - TokenManaging 주입(StorageKey 팩토리 — publishStoreFactory와 동형)

/// `any TokenManaging`을 요청 단위로 공급하는 팩토리. 운영은 요청 DB에 바인딩된 ``FluentTokenStore``를,
/// 테스트는 스텁을 주입한다(CI엔 DB 없음).
struct TokenStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any TokenManaging
}

extension Application {
    /// 요청 → `any TokenManaging` 팩토리. 미설정이면 ``TokenController``가 fail-closed(500).
    var tokenStoreFactory: (@Sendable (Request) -> any TokenManaging)? {
        get { storage[TokenStoreFactoryKey.self] }
        set { storage[TokenStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 토큰 스토어(미구성이면 nil — 컨트롤러가 500).
    var tokenStore: (any TokenManaging)? {
        application.tokenStoreFactory?(self)
    }
}

/// 토큰 스토어를 구성한다(`req.tokenStore` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentTokenStore``.
/// DB 연결은 지연되므로 configure 시점에 연결이 필요하지 않다.
func configureTokenStore(_ app: Application) {
    app.tokenStoreFactory = { request in
        FluentTokenStore(database: request.db, identity: request.publishIdentity, clientIP: AuthGuard.clientIP(request))
    }
}
