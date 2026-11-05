import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// SE-0378 `POST /login`을 **DB 없이** 검증한다(스텁 인증기 — 특정 토큰만 유효로 판정).
final class LoginRouteTests: XCTestCase {
    /// `token`과 정확히 일치하면 성공, 그 외엔 `AuthError.invalidToken`(PublishTokenAuthenticator와
    /// 동형 — 무효/만료를 구분하지 않고 일반화해 enumeration을 방지하는 실제 동작을 재현).
    struct StubAuthenticator: PublishAuthenticator {
        let validToken: String
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard bearer == validToken else { throw AuthError.invalidToken }
            return PublishIdentity(actorLabel: "ci", scopes: [.read, .write])
        }
    }

    private func withLoginApp(
        validToken: String = "valid-token",
        configureAuthenticator: Bool = true,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            if configureAuthenticator {
                app.publishAuthenticatorFactory = { _ in StubAuthenticator(validToken: validToken) }
            }
            try app.register(collection: LoginController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testLoginSucceedsWithBearerToken() async throws {
        try await withLoginApp { app in
            try await app.test(.POST, "/login", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "valid-token")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
            })
        }
    }

    /// SE-0378 Basic 모드: password를 토큰으로 해석, username은 무시(read 경로와 동일 패턴).
    func testLoginSucceedsWithBasicTokenIgnoringUsername() async throws {
        try await withLoginApp { app in
            try await app.test(.POST, "/login", beforeRequest: { req in
                req.headers.basicAuthorization = .init(username: "whatever", password: "valid-token")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
            })
        }
    }

    func testLoginFailsWithInvalidToken() async throws {
        try await withLoginApp { app in
            try await app.test(.POST, "/login", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "wrong-token")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer, Basic realm=\"swift-registry\"")
            })
        }
    }

    func testLoginFailsWithMissingAuthorization() async throws {
        try await withLoginApp { app in
            try await app.test(.POST, "/login", afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
        }
    }

    /// 인증기 미구성(구성 오류) — 인증 우회 방지를 위해 fail-closed 500(AuthGuard와 동일 원칙).
    func testLoginFailsClosedWhenAuthenticatorUnconfigured() async throws {
        try await withLoginApp(configureAuthenticator: false) { app in
            try await app.test(.POST, "/login", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "valid-token")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .internalServerError)
            })
        }
    }
}
