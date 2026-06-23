import Vapor

// MARK: - UserDirectory 주입(StorageKey 팩토리 — sessionStoreFactory와 동형)

struct UserDirectoryFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any UserDirectory
}

extension Application {
    /// 요청 → `any UserDirectory` 팩토리. 미설정이면 ``AuthController``가 fail-closed(500).
    var userDirectoryFactory: (@Sendable (Request) -> any UserDirectory)? {
        get { storage[UserDirectoryFactoryKey.self] }
        set { storage[UserDirectoryFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 사용자 디렉터리(미구성이면 nil — 컨트롤러가 500).
    var userDirectory: (any UserDirectory)? {
        application.userDirectoryFactory?(self)
    }
}

/// 사용자 디렉터리를 구성한다(`req.userDirectory` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentUserDirectory``.
func configureUserDirectory(_ app: Application) {
    app.userDirectoryFactory = { request in
        FluentUserDirectory(database: request.db)
    }
}
