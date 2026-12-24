import Testing
import SotoCore
import SotoS3
@testable import RegistryAPI

/// S3 구성·준비점검 분류 로직의 **인프라 없는** 단위 테스트(CI-safe). 실제 S3/MinIO 라운드트립은
/// `S3ArtifactStoreTests`(opt-in `RUN_S3_INTEGRATION_TESTS=1`)가 다룬다.
struct S3ConfigurationTests {

    // MARK: - 자격증명 정책(부분 자격증명 거부 — fail-closed)

    @Test
    func bothStaticCredentialsAccepted() {
        #expect(throws: Never.self) { try S3Settings.resolveCredentialProvider(accessKey: "id", secretKey: "secret") }
    }

    @Test
    func noStaticCredentialsFallsBackToDefaultChain() {
        #expect(throws: Never.self) { try S3Settings.resolveCredentialProvider(accessKey: nil, secretKey: nil) }
    }

    @Test
    func onlyAccessKeyThrows() {
        // 한쪽만 설정 → 조용한 default 폴백 대신 startup 오류(의도치 않은 ambient 자격증명 사용 방지).
        #expect(throws: S3ConfigError.partialStaticCredentials) { try S3Settings.resolveCredentialProvider(accessKey: "id", secretKey: nil) }
    }

    @Test
    func onlySecretKeyThrows() {
        #expect(throws: S3ConfigError.partialStaticCredentials) { try S3Settings.resolveCredentialProvider(accessKey: nil, secretKey: "secret") }
    }

    // MARK: - readyz 객체-부재 분류(404 → ready, 403·기타 → down)

    @Test
    func objectAbsentOn404() {
        // ListBucket 보유 시 부재 키는 404(NotFound), GET 경로는 NoSuchKey — 객체 부재 → ready.
        #expect(S3ArtifactStore.isObjectAbsent(S3ErrorType.notFound))
        #expect(S3ArtifactStore.isObjectAbsent(S3ErrorType.noSuchKey))
    }

    @Test
    func accessDeniedIsNotAbsent() {
        // 403(자격증명/정책 오류)은 객체 부재가 아님 → readyz down(설정 오류를 잡아야 함).
        #expect(!S3ArtifactStore.isObjectAbsent(S3ErrorType.accessDenied))
    }

    @Test
    func missingBucketIsNotAbsent() {
        // 버킷 자체 부재(구성 오류)는 객체 부재 신호로 보지 않음 → down.
        #expect(!S3ArtifactStore.isObjectAbsent(S3ErrorType.noSuchBucket))
    }

    @Test
    func transportErrorIsNotAbsent() {
        // 연결/DNS/TLS 등 응답 없는 장애 → down.
        struct TransportError: Error {}
        #expect(!S3ArtifactStore.isObjectAbsent(TransportError()))
    }
}
