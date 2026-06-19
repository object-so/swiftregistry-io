import Vapor
import SotoCore
import SotoS3

/// `AWSClient` 수명을 `Application`에 묶는다 — `AWSClient`는 deinit 전 **반드시 shutdown**해야 하며
/// (안 하면 trap), 비동기 종료 훅에서 `shutdown() async`를 호출한다(오류는 swallow하지 않고 로깅).
struct AWSClientShutdownHandler: LifecycleHandler {
    let client: AWSClient
    func shutdownAsync(_ application: Application) async {
        do { try await client.shutdown() } catch { application.logger.report(error: error) }
    }
}

/// 소스 아카이브 스토리지(S3/MinIO)를 env로 구성한다. 자격증명·버킷이 모두 있으면 `S3ArtifactStore`를
/// 주입하고 `AWSClient`를 lifecycle에 등록한다. 미설정이면 다운로드 라우트는 디스크립터가 있어도 500
/// (스토리지 미구성). `S3_ENDPOINT`가 비면 네이티브 AWS(virtual-host), 값이 있으면 MinIO(path-style 자동).
func configureArtifactStorage(_ app: Application) {
    guard let accessKey = Environment.get("S3_ACCESS_KEY_ID"), !accessKey.isEmpty,
          let secretKey = Environment.get("S3_SECRET_ACCESS_KEY"), !secretKey.isEmpty,
          let bucket = Environment.get("S3_BUCKET_ARTIFACTS"), !bucket.isEmpty else {
        app.logger.notice("S3 아티팩트 스토리지 미구성(S3_* env 부재) — 소스 아카이브 다운로드 비활성.")
        return
    }
    let endpoint = Environment.get("S3_ENDPOINT").flatMap { $0.isEmpty ? nil : $0 }
    let region = Region(rawValue: Environment.get("S3_REGION") ?? "us-east-1")
    let client = AWSClient(credentialProvider: .static(accessKeyId: accessKey, secretAccessKey: secretKey))
    let s3 = S3(client: client, region: region, endpoint: endpoint)
    app.lifecycle.use(AWSClientShutdownHandler(client: client))
    let store = S3ArtifactStore(s3: s3, bucket: bucket)
    app.artifactStoreFactory = { _ in store }
    app.logger.notice("S3 아티팩트 스토리지 구성: endpoint=\(endpoint ?? "(aws)") bucket=\(bucket)")
}
