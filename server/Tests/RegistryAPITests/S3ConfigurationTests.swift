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

    // MARK: - readyz 도달성 분류(403/404 → ready, 그 외 → down)

    func testReachableOnObjectAbsent() {
        // 부재 객체 HEAD: MinIO/full-access는 404(NotFound), GET 경로는 NoSuchKey — 둘 다 도달 가능 → ready.
        XCTAssertTrue(S3ArtifactStore.isReachableResponse(S3ErrorType.notFound))
        XCTAssertTrue(S3ArtifactStore.isReachableResponse(S3ErrorType.noSuchKey))
    }

    func testReachableOnAccessDenied() {
        // 최소권한 역할(probe key에 권한 없음)은 403 — S3가 응답했으므로 스토리지는 도달 가능 → ready.
        XCTAssertTrue(S3ArtifactStore.isReachableResponse(S3ErrorType.accessDenied))
    }

    func testNotReachableOnMissingBucket() {
        // 버킷 자체 부재(구성 오류)는 도달성 신호가 아님 → down.
        XCTAssertFalse(S3ArtifactStore.isReachableResponse(S3ErrorType.noSuchBucket))
    }

    func testNotReachableOnTransportError() {
        // 연결/DNS/TLS 등 응답 없는 장애 → down.
        struct TransportError: Error {}
        XCTAssertFalse(S3ArtifactStore.isReachableResponse(TransportError()))
    }
}
