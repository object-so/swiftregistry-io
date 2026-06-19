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

/// env에서 S3/MinIO 설정을 읽어 `AWSClient` + `S3` + 버킷을 구성하는 공유 빌더(라우트 스토어·시드 공용).
enum S3Settings {
    /// 버킷(`S3_BUCKET_ARTIFACTS`)이 있으면 (client, s3, bucket)을, 없으면 nil(미구성)을 반환한다.
    /// 자격증명: 정적(`S3_ACCESS_KEY_ID`/`S3_SECRET_ACCESS_KEY`)이 모두 있으면 그걸, 없으면 **기본 provider
    /// 체인**(AWS 인스턴스 프로필·ECS task role·`AWS_*` 등 — 운영에 정적 시크릿 강제 금지). 주소 방식:
    /// `S3_FORCE_PATH_STYLE=false`면 virtual-host, 그 외(커스텀 endpoint=MinIO)는 기본 path-style.
    /// **반환된 `client`는 호출자가 shutdown 책임을 진다.**
    static func build() -> (client: AWSClient, s3: S3, bucket: String)? {
        guard let bucket = Environment.get("S3_BUCKET_ARTIFACTS"), !bucket.isEmpty else { return nil }
        let endpoint = Environment.get("S3_ENDPOINT").flatMap { $0.isEmpty ? nil : $0 }
        let region = Region(rawValue: Environment.get("S3_REGION") ?? "us-east-1")

        let credentialProvider: CredentialProviderFactory
        if let accessKey = Environment.get("S3_ACCESS_KEY_ID"), !accessKey.isEmpty,
           let secretKey = Environment.get("S3_SECRET_ACCESS_KEY"), !secretKey.isEmpty {
            credentialProvider = .static(accessKeyId: accessKey, secretAccessKey: secretKey)
        } else {
            credentialProvider = .default
        }
        var options: AWSServiceConfig.Options = []
        if Environment.get("S3_FORCE_PATH_STYLE") == "false" { options.insert(.s3ForceVirtualHost) }

        let client = AWSClient(credentialProvider: credentialProvider)
        let s3 = S3(client: client, region: region, endpoint: endpoint, options: options)
        return (client, s3, bucket)
    }
}

/// 소스 아카이브 스토리지(S3/MinIO)를 env로 구성한다. 버킷이 있으면 `S3ArtifactStore`를 주입하고
/// `AWSClient`를 lifecycle에 등록한다. 미구성이면 다운로드 라우트는 디스크립터가 있어도 500.
func configureArtifactStorage(_ app: Application) {
    guard let (client, s3, bucket) = S3Settings.build() else {
        app.logger.notice("S3 아티팩트 스토리지 미구성(S3_BUCKET_ARTIFACTS 부재) — 소스 아카이브 다운로드 비활성.")
        return
    }
    app.lifecycle.use(AWSClientShutdownHandler(client: client))
    let store = S3ArtifactStore(s3: s3, bucket: bucket, logger: app.logger)
    app.artifactStoreFactory = { _ in store }
    app.logger.notice("S3 아티팩트 스토리지 구성: bucket=\(bucket)")
}
