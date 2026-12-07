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

/// S3 구성 오류(startup fail-closed).
enum S3ConfigError: Error, Equatable, CustomStringConvertible {
    case partialStaticCredentials
    var description: String {
        "S3_ACCESS_KEY_ID와 S3_SECRET_ACCESS_KEY는 둘 다 설정하거나 둘 다 비워야 합니다(한쪽만 설정 시 기본 provider 체인으로 조용히 폴백하는 것을 방지)."
    }
}

/// env에서 S3/MinIO 설정을 읽어 `AWSClient` + `S3` + 버킷을 구성하는 공유 빌더(라우트 스토어·시드 공용).
public enum S3Settings {
    /// 버킷(`S3_BUCKET_ARTIFACTS`)이 있으면 (client, s3, bucket)을, 없으면 nil(미구성)을 반환한다.
    /// 자격증명: 정적(`S3_ACCESS_KEY_ID`/`S3_SECRET_ACCESS_KEY`)이 **둘 다** 있으면 그걸, 둘 다 없으면 **기본
    /// provider 체인**(AWS 인스턴스 프로필·ECS task role·`AWS_*` 등), **한쪽만** 있으면 startup 오류.
    /// 리전: `S3_REGION` → `AWS_REGION` → `AWS_DEFAULT_REGION` → `us-east-1`(MinIO 등 임의 리전 허용).
    /// 주소: `S3_FORCE_PATH_STYLE=false`면 virtual-host, 그 외(커스텀 endpoint=MinIO)는 기본 path-style.
    /// **반환된 `client`는 호출자가 shutdown 책임을 진다.**
    /// 정적 자격증명 정책(순수 — env 비의존, 테스트 가능): **둘 다** 있으면 `.static`, **둘 다** 없으면
    /// `.default`(기본 provider 체인), **한쪽만** 있으면 ``S3ConfigError/partialStaticCredentials``(fail-closed).
    static func resolveCredentialProvider(accessKey: String?, secretKey: String?) throws -> CredentialProviderFactory {
        switch (accessKey, secretKey) {
        case let (access?, secret?): return .static(accessKeyId: access, secretAccessKey: secret)
        case (nil, nil): return .default
        default: throw S3ConfigError.partialStaticCredentials   // 한쪽만 → 조용한 폴백 방지.
        }
    }

    /// env 값을 읽되 **빈 문자열은 미설정(nil)** 으로 본다(빈 override가 fallback을 가로채지 않도록).
    static func nonEmptyEnv(_ key: String) -> String? {
        Environment.get(key).flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func configuration() throws -> (credentialProvider: CredentialProviderFactory, region: Region, endpoint: String?, bucket: String, options: AWSServiceConfig.Options)? {
        guard let bucket = nonEmptyEnv("S3_BUCKET_ARTIFACTS") else { return nil }
        let endpoint = nonEmptyEnv("S3_ENDPOINT")
        // 빈 S3_REGION이 표준 AWS 변수 fallback을 가로채지 않도록 각 단계도 빈 문자열을 건너뛴다.
        let regionName = nonEmptyEnv("S3_REGION") ?? nonEmptyEnv("AWS_REGION") ?? nonEmptyEnv("AWS_DEFAULT_REGION") ?? "us-east-1"
        let region = Region(rawValue: regionName)

        // 자격증명은 `*_FILE` 규약을 지원한다(#320) — 컨테이너 env 평문 노출을 줄인다.
        // 키 ID 와 시크릿은 **쌍**이므로 한쪽만 파일로 받으면 혼란스럽다. 둘 다 지원한다.
        let credentialProvider = try resolveCredentialProvider(
            accessKey: try secretEnv("S3_ACCESS_KEY_ID"),
            secretKey: try secretEnv("S3_SECRET_ACCESS_KEY")
        )
        var options: AWSServiceConfig.Options = []
        if Environment.get("S3_FORCE_PATH_STYLE") == "false" { options.insert(.s3ForceVirtualHost) }

        return (credentialProvider, region, endpoint, bucket, options)
    }

    static func build() throws -> (client: AWSClient, s3: S3, bucket: String)? {
        guard let settings = try configuration() else { return nil }
        let client = AWSClient(credentialProvider: settings.credentialProvider)
        let s3 = S3(client: client, region: settings.region, endpoint: settings.endpoint, options: settings.options)
        return (client, s3, settings.bucket)
    }
}

/// 소스 아카이브 스토리지(S3/MinIO)를 env로 구성한다. 버킷이 있으면 `S3ArtifactStore`를 주입하고
/// `AWSClient`를 lifecycle에 등록한다. 미구성이면 다운로드 라우트는 디스크립터가 있어도 500.
/// - Throws: 부분 정적 자격증명 등 구성 오류 시 ``S3ConfigError``(startup 실패).
func configureArtifactStorage(_ app: Application) throws {
    guard let settings = try S3Settings.configuration() else {
        app.logger.notice("S3 아티팩트 스토리지 미구성(S3_BUCKET_ARTIFACTS 부재) — 소스 아카이브 다운로드 비활성.")
        return
    }
    let client = AWSClient(credentialProvider: settings.credentialProvider)
    let s3 = S3(client: client, region: settings.region, endpoint: settings.endpoint, options: settings.options)
    let probeClient = AWSClient(credentialProvider: settings.credentialProvider, retryPolicy: .noRetry)
    let probe = S3(client: probeClient, region: settings.region, endpoint: settings.endpoint,
        timeout: S3ArtifactStore.readinessTimeout, options: settings.options)
    app.lifecycle.use(AWSClientShutdownHandler(client: client))
    app.lifecycle.use(AWSClientShutdownHandler(client: probeClient))
    let store = S3ArtifactStore(s3: s3, bucket: settings.bucket, logger: app.logger,
                                downloadEndpoint: S3Settings.nonEmptyEnv("S3_DOWNLOAD_ENDPOINT"), readinessS3: probe)
    app.artifactStoreFactory = { _ in store }
    app.logger.notice("S3 아티팩트 스토리지 구성: bucket=\(settings.bucket)")
}
