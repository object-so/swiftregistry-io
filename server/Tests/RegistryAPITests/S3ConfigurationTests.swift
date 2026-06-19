import XCTest
import SotoCore
import SotoS3
@testable import RegistryAPI

/// S3 구성·준비점검 분류 로직의 **인프라 없는** 단위 테스트(CI-safe). 실제 S3/MinIO 라운드트립은
/// `S3ArtifactStoreTests`(opt-in `RUN_S3_INTEGRATION_TESTS=1`)가 다룬다.
final class S3ConfigurationTests: XCTestCase {

    // MARK: - 자격증명 정책(부분 자격증명 거부 — fail-closed)

    func testBothStaticCredentialsAccepted() {
        XCTAssertNoThrow(try S3Settings.resolveCredentialProvider(accessKey: "id", secretKey: "secret"))
    }

    func testNoStaticCredentialsFallsBackToDefaultChain() {
        XCTAssertNoThrow(try S3Settings.resolveCredentialProvider(accessKey: nil, secretKey: nil))
    }

    func testOnlyAccessKeyThrows() {
        // 한쪽만 설정 → 조용한 default 폴백 대신 startup 오류(의도치 않은 ambient 자격증명 사용 방지).
        XCTAssertThrowsError(try S3Settings.resolveCredentialProvider(accessKey: "id", secretKey: nil)) { error in
            XCTAssertEqual(error as? S3ConfigError, .partialStaticCredentials)
        }
    }

    func testOnlySecretKeyThrows() {
        XCTAssertThrowsError(try S3Settings.resolveCredentialProvider(accessKey: nil, secretKey: "secret")) { error in
            XCTAssertEqual(error as? S3ConfigError, .partialStaticCredentials)
        }
    }

    // MARK: - readyz 객체-부재 분류(404 → ready, 403·기타 → down)

    func testObjectAbsentOn404() {
        // ListBucket 보유 시 부재 키는 404(NotFound), GET 경로는 NoSuchKey — 객체 부재 → ready.
        XCTAssertTrue(S3ArtifactStore.isObjectAbsent(S3ErrorType.notFound))
        XCTAssertTrue(S3ArtifactStore.isObjectAbsent(S3ErrorType.noSuchKey))
    }

    func testAccessDeniedIsNotAbsent() {
        // 403(자격증명/정책 오류)은 객체 부재가 아님 → readyz down(설정 오류를 잡아야 함).
        XCTAssertFalse(S3ArtifactStore.isObjectAbsent(S3ErrorType.accessDenied))
    }

    func testMissingBucketIsNotAbsent() {
        // 버킷 자체 부재(구성 오류)는 객체 부재 신호로 보지 않음 → down.
        XCTAssertFalse(S3ArtifactStore.isObjectAbsent(S3ErrorType.noSuchBucket))
    }

    func testTransportErrorIsNotAbsent() {
        // 연결/DNS/TLS 등 응답 없는 장애 → down.
        struct TransportError: Error {}
        XCTAssertFalse(S3ArtifactStore.isObjectAbsent(TransportError()))
    }
}
