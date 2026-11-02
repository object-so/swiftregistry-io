import Vapor

// MARK: - SessionManaging 주입(StorageKey 팩토리 — tokenStoreFactory와 동형)

struct SessionStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any SessionManaging
}

extension Application {
    /// 요청 → `any SessionManaging` 팩토리. 미설정이면 ``SessionGuard``/``AuthController``가 fail-closed(500).
    var sessionStoreFactory: (@Sendable (Request) -> any SessionManaging)? {
        get { storage[SessionStoreFactoryKey.self] }
        set { storage[SessionStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 세션 스토어(미구성이면 nil — fail-closed 500).
    var sessionStore: (any SessionManaging)? {
        application.sessionStoreFactory?(self)
    }
}

/// 세션 스토어를 구성한다(`req.sessionStore` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentSessionStore``.
func configureSessionStore(_ app: Application) {
    app.accountSecurityFactory = { request in
        guard let tokens = request.application.tokenHasher else { preconditionFailure("Session configuration requires TokenHasher") }
        return AccountSecurityStore(database: request.db, tokens: tokens)
    }
    app.sessionStoreFactory = { request in
        FluentSessionStore(database: request.db, clientIP: AuthGuard.clientIP(request))
    }
}
