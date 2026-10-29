import Vapor

// MARK: - PublishStore 주입(StorageKey 팩토리 — artifactStoreFactory와 동형)

/// `any PublishStore`를 요청 단위로 공급하는 팩토리. 운영은 요청 DB에 바인딩된 `FluentPublishStore`(PR4d)를,
/// 테스트는 스텁을 주입한다(CI엔 DB 없음).
struct PublishStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any PublishStore
}

extension Application {
    /// 요청 → `any PublishStore` 팩토리. 미설정이면 ``PublishController``가 fail-closed(500).
    var publishStoreFactory: (@Sendable (Request) -> any PublishStore)? {
        get { storage[PublishStoreFactoryKey.self] }
        set { storage[PublishStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 발행 영속 스토어(미구성이면 nil — 컨트롤러가 500).
    var publishStore: (any PublishStore)? {
        application.publishStoreFactory?(self)
    }
}

/// 발행 영속 스토어를 구성한다(`req.publishStore` 팩토리 등록) — 운영은 요청 DB에 바인딩된
/// ``FluentPublishStore``. `artifactStoreFactory`/`packageQueryFactory`와 동형(요청 스코프). DB 연결은
/// 지연되므로 configure 시점에 연결이 필요하지 않다.
func configurePublishStore(_ app: Application) {
    app.publishStoreFactory = { request in
        FluentPublishStore(database: request.db, clientIP: AuthGuard.clientIP(request))
    }
}
