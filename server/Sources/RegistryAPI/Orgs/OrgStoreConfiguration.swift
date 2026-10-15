import Vapor

// MARK: - OrgManaging 주입(StorageKey 팩토리 — tokenStoreFactory와 동형)

struct OrgStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any OrgManaging
}

extension Application {
    /// 요청 → `any OrgManaging` 팩토리. 미설정이면 ``OrgController``가 fail-closed(500).
    var orgStoreFactory: (@Sendable (Request) -> any OrgManaging)? {
        get { storage[OrgStoreFactoryKey.self] }
        set { storage[OrgStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 조직 스토어(미구성이면 nil — 컨트롤러가 500).
    var orgStore: (any OrgManaging)? {
        application.orgStoreFactory?(self)
    }
}

/// 조직 스토어를 구성한다(`req.orgStore` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentOrgStore``.
func configureOrgStore(_ app: Application) {
    app.orgStoreFactory = { request in
        FluentOrgStore(database: request.db, clientIP: AuthGuard.clientIP(request))
    }
}
