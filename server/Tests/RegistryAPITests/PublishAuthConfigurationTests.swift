import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// ``configurePublishAuth``의 부팅 시 pepper 강제(fail-closed)를 **DB 없이** 검증한다. 환경변수 변이를
/// 피하기 위해 pepper/envToken을 명시 인자로 받는 테스트 코어를 호출한다.
final class PublishAuthConfigurationTests: XCTestCase {
    private func withApp(_ environment: Environment, _ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(environment)
        do {
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testProductionWithoutPepperFailsClosed() async throws {
        try await withApp(.production) { app in
            XCTAssertThrowsError(try configurePublishAuth(app, pepper: nil, envToken: nil)) { error in
                XCTAssertTrue(error is PublishAuthConfigurationError,
                              "운영에서 pepper 없이 구성하면 missingPepper로 부팅이 중단돼야 한다")
            }
        }
    }

    func testProductionWithPepperSucceeds() async throws {
        try await withApp(.production) { app in
            XCTAssertNoThrow(try configurePublishAuth(app, pepper: "prod-pepper", envToken: nil))
            XCTAssertNotNil(app.publishAuthenticatorFactory)
        }
    }

    func testTestingWithoutPepperIsAllowedButDisablesDBTokens() async throws {
        // dev/test에서는 pepper가 없어도 부팅은 성공한다(DB 토큰 경로는 비활성). 팩토리는 등록된다.
        try await withApp(.testing) { app in
            XCTAssertNoThrow(try configurePublishAuth(app, pepper: nil, envToken: nil))
            XCTAssertNotNil(app.publishAuthenticatorFactory)
        }
    }

    func testTokenHasherIsExposedWhenPepperSet() async throws {
        // pepper가 있으면 발급용 app.tokenHasher가 노출된다(발급 토큰 해시 == 인증 해시).
        try await withApp(.testing) { app in
            XCTAssertNoThrow(try configurePublishAuth(app, pepper: "x", envToken: nil))
            XCTAssertNotNil(app.tokenHasher)
        }
    }

    func testTokenHasherIsNilWithoutPepper() async throws {
        // dev/test에서 pepper가 없으면 app.tokenHasher는 nil → 토큰 발급 비활성(503).
        try await withApp(.testing) { app in
            XCTAssertNoThrow(try configurePublishAuth(app, pepper: nil, envToken: nil))
            XCTAssertNil(app.tokenHasher)
        }
    }

    func testProductionDisablesPublishTokenBackdoor() {
        // PUBLISH_TOKEN(dev 정적 백도어)은 운영에서 무력화되고 dev/test에선 그대로 통과한다(fail-closed).
        XCTAssertNil(PublishTokenAuthenticator.devEnvToken("dev-secret", environment: .production))
        XCTAssertEqual(PublishTokenAuthenticator.devEnvToken("dev-secret", environment: .testing), "dev-secret")
        XCTAssertEqual(PublishTokenAuthenticator.devEnvToken("dev-secret", environment: .development), "dev-secret")
        XCTAssertNil(PublishTokenAuthenticator.devEnvToken(nil, environment: .development))
    }
}
