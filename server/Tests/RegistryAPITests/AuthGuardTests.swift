import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// ``AuthGuard``를 **DB 없이** 검증한다(StubPublishAuthenticator 주입 + 가드된 테스트 라우트).
final class AuthGuardTests: XCTestCase {
    /// 주입형 스텁 인증기.
    struct StubPublishAuthenticator: PublishAuthenticator {
        var identity: PublishIdentity?
        var error: AuthError?
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            if let error { throw error }
            return identity ?? PublishIdentity(scopes: [.write])
        }
    }

    private func withGuardedApp(
        authenticator: (any PublishAuthenticator)?,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            app.middleware.use(ProblemErrorMiddleware())
            if let authenticator { app.publishAuthenticatorFactory = { _ in authenticator } }
            app.grouped(AuthGuard()).get("guarded") { req -> Response in
                let response = Response(status: .ok)
                response.headers.replaceOrAdd(name: "X-Actor", value: req.publishIdentity?.actorLabel ?? "")
                return response
            }
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testMissingCredentialsReturns401() async throws {
        try await withGuardedApp(authenticator: StubPublishAuthenticator()) { app in
            try await app.test(.GET, "guarded") { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer")
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testInvalidTokenReturns401() async throws {
        try await withGuardedApp(authenticator: StubPublishAuthenticator(error: .invalidToken)) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer bad"]) { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer")
            }
        }
    }

    func testExpiredTokenReturns401() async throws {
        try await withGuardedApp(authenticator: StubPublishAuthenticator(error: .expired)) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer expired"]) { res async in
                XCTAssertEqual(res.status, .unauthorized)
            }
        }
    }

    func testWriteScopeMissingReturns403() async throws {
        let readOnly = StubPublishAuthenticator(identity: PublishIdentity(actorLabel: "ro", scopes: [.read]))
        try await withGuardedApp(authenticator: readOnly) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer ro"]) { res async in
                XCTAssertEqual(res.status, .forbidden)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testValidWriteTokenPassesAndExposesIdentity() async throws {
        let writer = StubPublishAuthenticator(identity: PublishIdentity(actorLabel: "ci-deploy", scopes: [.read, .write]))
        try await withGuardedApp(authenticator: writer) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: "X-Actor"), "ci-deploy")
            }
        }
    }

    func testPackagePublishScopeTokenPasses() async throws {
        // Phase 4 세분 스코프: package:publish 토큰은 publish 가드(기본 require)를 통과한다.
        let publisher = StubPublishAuthenticator(identity: PublishIdentity(actorLabel: "pub", scopes: [.packagePublish]))
        try await withGuardedApp(authenticator: publisher) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: "X-Actor"), "pub")
            }
        }
    }

    func testPackageReadOnlyScopeReturns403() async throws {
        // package:read만 가진 토큰은 publish를 할 수 없다(read-only는 publish 거부 — 핵심 규칙).
        let readOnly = StubPublishAuthenticator(identity: PublishIdentity(actorLabel: "ro", scopes: [.packageRead]))
        try await withGuardedApp(authenticator: readOnly) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer ro"]) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testEnvIdentityMatchesGrantsWriteScope() {
        // 개발용 PUBLISH_TOKEN 정적 경로(DB 무관): 일치 → read+write 신원, 라벨은 env 표식.
        let identity = PublishTokenAuthenticator.envIdentity(bearer: "dev-token", envToken: "dev-token")
        XCTAssertEqual(identity?.actorLabel, "env:PUBLISH_TOKEN")
        XCTAssertEqual(identity?.scopes, [.read, .write])
        XCTAssertTrue(identity?.hasScope(.write) ?? false)
    }

    func testEnvIdentityRejectsMismatchAndDisabled() {
        // 불일치 → nil(401 유발), envToken 미설정 → 항상 nil(비활성, fail-closed).
        XCTAssertNil(PublishTokenAuthenticator.envIdentity(bearer: "wrong", envToken: "dev-token"))
        XCTAssertNil(PublishTokenAuthenticator.envIdentity(bearer: "anything", envToken: nil))
        XCTAssertNil(PublishTokenAuthenticator.envIdentity(bearer: "", envToken: ""))
    }

    func testNoAuthenticatorConfiguredFailsClosed() async throws {
        // 인증기 미구성 → fail-closed(500), 인증 우회 금지.
        try await withGuardedApp(authenticator: nil) { app in
            try await app.test(.GET, "guarded", headers: ["Authorization": "Bearer x"]) { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
    }
}
