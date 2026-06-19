import Vapor

/// `any ArtifactStore`를 요청 단위로 공급하는 팩토리(`packageQueryFactory`와 동형). 운영은 env로 구성한
/// `S3ArtifactStore`(PR5b)를, DB/S3 없는 테스트는 인메모리 스텁을 주입한다. 미설정(스토리지 미구성)이면
/// nil이며, 다운로드 라우트는 디스크립터가 존재해도 스토어가 없으면 500으로 응답한다(구성 오류).
struct ArtifactStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any ArtifactStore
}

extension Application {
    /// 요청 → `any ArtifactStore` 팩토리. 미설정이면 소스 아카이브 스토리지가 구성되지 않은 상태.
    var artifactStoreFactory: (@Sendable (Request) -> any ArtifactStore)? {
        get { storage[ArtifactStoreFactoryKey.self] }
        set { storage[ArtifactStoreFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 아티팩트 스토어(없으면 nil — 스토리지 미구성).
    var artifactStore: (any ArtifactStore)? {
        application.artifactStoreFactory?(self)
    }
}
