import Vapor

// MARK: - MirrorManaging 주입(StorageKey 팩토리 — orgStoreFactory와 동형, #74)

struct MirrorStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any MirrorManaging
}

extension Application {
    /// 요청 → `any MirrorManaging` 팩토리. 미설정이면 ``MirrorController``가 fail-closed(500).
    var mirrorStoreFactory: (@Sendable (Request) -> any MirrorManaging)? {
        get { storage[MirrorStoreFactoryKey.self] }
        set { storage[MirrorStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 미러 스토어(미구성이면 nil — 컨트롤러가 500).
    var mirrorStore: (any MirrorManaging)? {
        application.mirrorStoreFactory?(self)
    }
}

/// 미러 스토어를 구성한다(`req.mirrorStore` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentMirrorStore``.
func configureMirrorStore(_ app: Application) {
    app.mirrorStoreFactory = { request in
        FluentMirrorStore(database: request.db, clientIP: AuthGuard.clientIP(request))
    }
}
