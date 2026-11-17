import XCTVapor
import RegistryCore
import Redis
@testable import RegistryAPI

final class RegistryRateLimitTests: XCTestCase {
    actor RedisTestClient {
        let connection: RedisConnection
        init(connection: sending RedisConnection) { self.connection = connection }
        func consume(key: String, limit: Int, window: Int) async throws -> Int {
            try await RegistryRateLimitMiddleware.redisRetryAfter(connection, key: key, limit: limit, window: window).get()
        }
        func count(key: String) async throws -> Int? {
            try await connection.send(command: "GET", with: [.init(from: key)]).map { $0.int }.get()
        }
        func ttl(key: String) async throws -> Int? {
            try await connection.send(command: "TTL", with: [.init(from: key)]).map { $0.int }.get()
        }
        func expire(key: String, seconds: Int) async throws -> Int? {
            try await connection.send(command: "EXPIRE", with: [.init(from: key), .init(from: seconds)]).map { $0.int }.get()
        }
        func close(key: String) async {
            _ = try? await connection.send(command: "DEL", with: [.init(from: key)]).map { _ in () }.get()
            try? await connection.close().get()
        }
    }

    actor Authenticator: PublishAuthenticator {
        let identity: PublishIdentity
        var calls = 0
        init(scopes: [TokenScope] = [.read, .write]) {
            identity = PublishIdentity(tokenID: UUID(), scopes: scopes)
        }
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            calls += 1
            guard bearer == "good" else { throw AuthError.invalidToken }
            return identity
        }
    }

    private func withLimitedApp(_ body: (Application, Authenticator) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let auth = Authenticator()
        do {
            app.middleware.use(ProblemErrorMiddleware())
            app.publishAuthenticatorFactory = { _ in auth }
            try configureRegistryRateLimiting(app, settings: .init(anonymous: 1, authenticated: 3, windowSeconds: 60))
            app.grouped(ReadIdentityMiddleware()).get(":scope", "probe") { _ in HTTPStatus.ok }
            app.grouped(AuthGuard(allowBasic: true)).on(.PUT, ":scope", "probe", ":version") { _ in HTTPStatus.ok }
            app.get("healthz") { _ in HTTPStatus.ok }
            try app.register(collection: LoginController())
            try await body(app, auth)
            try await app.asyncShutdown()
        } catch {
            try await app.asyncShutdown()
            throw error
        }
    }

    private struct ServiceAuthenticator: PublishAuthenticator {
        let organizationID: UUID, accountID: UUID, first: UUID, second: UUID
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard ["service-one-fixture", "service-two-fixture"].contains(bearer) else { throw AuthError.invalidToken }
            return PublishIdentity(organizationID: organizationID, serviceAccountID: accountID,
                                   serviceCredentialID: bearer == "service-one-fixture" ? first : second, scopes: [.packageRead])
        }
    }

    private actor CapturedKeys {
        var values: [String] = []
        func consume(_ key: String) -> Int { values.append(key); return 0 }
        func all() -> [String] { values }
    }

    func testServiceCredentialsHaveDistinctStableBucketsForBearerAndBasic() async throws {
        let app = try await Application.make(.testing)
        let first = UUID(), second = UUID(), keys = CapturedKeys()
        let auth = ServiceAuthenticator(organizationID: UUID(), accountID: UUID(), first: first, second: second)
        do {
            app.publishAuthenticatorFactory = { _ in auth }
            app.middleware.use(RegistryRateLimitMiddleware(settings: .init(anonymous: 10, authenticated: 20, windowSeconds: 60)) {
                _, key, _, _ in await keys.consume(key)
            })
            app.get(":scope", "probe") { _ in HTTPStatus.ok }
            for (token, basic) in [("service-one-fixture", false), ("service-one-fixture", true),
                                   ("service-one-fixture", false), ("service-two-fixture", false)] {
                var headers = HTTPHeaders()
                if basic { headers.basicAuthorization = .init(username: "token", password: token) }
                else { headers.bearerAuthorization = .init(token: token) }
                try await app.test(.GET, "fixture/probe", headers: headers) { response async in XCTAssertEqual(response.status, .ok) }
            }
            let values = await keys.all()
            let serviceKeys = values.filter { $0.contains(":service-credential:") }
            XCTAssertEqual(serviceKeys, [
                "swr:rate-limit:service-credential:" + first.uuidString,
                "swr:rate-limit:service-credential:" + first.uuidString,
                "swr:rate-limit:service-credential:" + first.uuidString,
                "swr:rate-limit:service-credential:" + second.uuidString
            ])
            XCTAssertFalse(values.contains { $0.contains("service-one-fixture") || $0.contains("service-two-fixture") || $0.contains("local-token") })
            try await app.asyncShutdown()
        } catch { try? await app.asyncShutdown(); throw error }
    }

    func testManagementBasicDoesNotAuthenticateOrPopulateRateLimitIdentity() async throws {
        try await withLimitedApp { app, auth in
            app.grouped(AuthGuard()).get("api", "tokens") { _ in HTTPStatus.ok }
            try await app.test(.GET, "api/tokens", headers: ["Authorization": "Basic dXNlcjpnb29k"]) { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer")
            }
            let basicCalls = await auth.calls
            XCTAssertEqual(basicCalls, 0)
            try await app.test(.GET, "api/tokens", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            let bearerCalls = await auth.calls
            XCTAssertEqual(bearerCalls, 1)
        }
    }

    func testDashboardChallengesShareAnIPBudgetBeforeCredentialDecoding() async throws {
        try await withLimitedApp { app, _ in
            app.post("api", "auth", "passkey", "options") { _ in HTTPStatus.ok }
            app.post("api", "auth", "login", "totp") { _ in HTTPStatus.ok }
            try await app.test(.POST, "api/auth/passkey/options") { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.POST, "api/auth/login/totp") { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
            }
        }
    }

    func testOperatorAuthenticationHasSeparateAnonymousBudgetWithoutCustomerBearerUpgrade() async throws {
        try await withLimitedApp { app, auth in
            app.post("api", "operator", "auth", "passkey", "options") { _ in HTTPStatus.ok }
            app.post("api", "operator", "auth", "invitation", "complete") { _ in HTTPStatus.ok }
            app.post("api", "auth", "passkey", "options") { _ in HTTPStatus.ok }
            try await app.test(.POST, "api/operator/auth/passkey/options", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.POST, "api/operator/auth/invitation/complete", headers: ["Authorization": "Basic dXNlcjpnb29k"]) { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
                XCTAssertNotNil(res.headers.first(name: "Retry-After"))
            }
            try await app.test(.POST, "api/auth/passkey/options") { res async in
                XCTAssertEqual(res.status, .ok, "운영자와 사용자 인증의 IP 예산은 분리되어야 합니다.")
            }
            let calls = await auth.calls
            XCTAssertEqual(calls, 0, "고객 토큰으로 운영자 인증의 익명 상한을 높일 수 없어야 합니다.")
        }
    }

    func testSocialProvidersAndCallbacksShareTheDashboardBudgetWithoutBearerUpgrade() async throws {
        try await withLimitedApp { app, auth in
            app.middleware.use(DashboardCachePolicyMiddleware(), at: .beginning)
            app.post("api", "auth", "social", ":provider", "start") { _ in HTTPStatus.ok }
            app.get("api", "auth", "social", ":provider", "callback") { _ in HTTPStatus.ok }
            try await app.test(.POST, "api/auth/social/github/start") { res async in XCTAssertEqual(res.status, .ok) }
            try await app.test(.GET, "api/auth/social/google/callback", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
                XCTAssertEqual(res.headers.first(name: "Referrer-Policy"), "no-referrer")
            }
            let calls = await auth.calls
            XCTAssertEqual(calls, 0)
        }
    }

    func testConfiguredRegistryRejectsExcessAnonymousRequestsBeforeHandler() async throws {
        let app = try await Application.make(.testing)
        do {
            app.get(":scope", "probe") { _ in HTTPStatus.ok }
            try await configure(app)
            for _ in 0..<60 {
                try await app.test(.GET, "acme/probe") { res async in
                    XCTAssertEqual(res.status, .ok)
                }
            }
            for headers: HTTPHeaders in [["X-Forwarded-For": "192.0.2.99"], ["Forwarded": "for=192.0.2.100"]] {
                try await app.test(.GET, "acme/probe", headers: headers) { res async in
                    XCTAssertEqual(res.status, .tooManyRequests)
                    XCTAssertNotNil(res.headers.first(name: "Retry-After"))
                    XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                    XCTAssertTrue(res.headers.first(name: "Vary")?.contains("Authorization") == true)
                }
            }
            try await app.asyncShutdown()
        } catch {
            try await app.asyncShutdown()
            throw error
        }
    }

    func testValidBearerAndBasicUseAuthenticatedLimitWithoutAuthenticatingTwice() async throws {
        for headers: HTTPHeaders in [["Authorization": "Bearer good"], ["Authorization": "Basic dXNlcjpnb29k"]] {
            try await withLimitedApp { app, auth in
                for _ in 0..<3 {
                    try await app.test(.GET, "acme/probe", headers: headers) { res async in
                        XCTAssertEqual(res.status, .ok)
                    }
                }
                let calls = await auth.calls
                XCTAssertEqual(calls, 3)
                try await app.test(.GET, "acme/probe", headers: headers) { res async in
                    XCTAssertEqual(res.status, .tooManyRequests)
                    XCTAssertEqual(res.headers.first(name: "Cache-Control"), "no-store")
                }
                let afterBlocked = await auth.calls
                XCTAssertEqual(afterBlocked, 3, "IP 상한은 인증 DB 조회보다 먼저 거부해야 합니다.")
            }
        }
    }

    func testLoginAuthenticatesOnceForValidAndInvalidCredentials() async throws {
        for prefix in ["Bearer ", "Basic "] {
            try await withLimitedApp { app, auth in
                let good = prefix == "Bearer " ? "good" : "dXNlcjpnb29k"
                let bad = prefix == "Bearer " ? "bad" : "dXNlcjpiYWQ="
                try await app.test(.POST, "login", headers: ["Authorization": prefix + good]) { res async in
                    XCTAssertEqual(res.status, .ok)
                }
                let validCalls = await auth.calls
                XCTAssertEqual(validCalls, 1)
                try await app.test(.POST, "login", headers: ["Authorization": prefix + bad]) { res async in
                    XCTAssertEqual(res.status, .unauthorized)
                }
                let invalidCalls = await auth.calls
                XCTAssertEqual(invalidCalls, 2)
            }
        }
    }

    func testRotatingInvalidTokensStayInAnonymousBucket() async throws {
        try await withLimitedApp { app, _ in
            try await app.test(.GET, "acme/probe", headers: ["Authorization": "Bearer invalid-one"]) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.GET, "acme/probe", headers: ["Authorization": "Bearer invalid-two"]) { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
            }
            for _ in 0..<5 {
                try await app.test(.GET, "healthz") { res async in XCTAssertEqual(res.status, .ok) }
            }
        }
    }

    func testBasicAndBearerPublishShareBudgetAndCachedIdentity() async throws {
        try await withLimitedApp { app, auth in
            for authorization in ["Basic dXNlcjpnb29k", "Bearer good", "Basic b3RoZXI6Z29vZA=="] {
                try await app.test(.PUT, "acme/probe/1.0.0", headers: ["Authorization": authorization]) { res async in
                    XCTAssertEqual(res.status, .ok)
                }
            }
            let calls = await auth.calls
            XCTAssertEqual(calls, 3)
            try await app.test(.PUT, "acme/probe/1.0.0", headers: ["Authorization": "Basic dXNlcjpnb29k"]) { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
            }
            let blockedCalls = await auth.calls
            XCTAssertEqual(blockedCalls, 3)
        }
    }

    func testPublishRetainsScopeAuthorizationAndUsesOneAuthentication() async throws {
        try await withLimitedApp { app, _ in
            let readOnly = Authenticator(scopes: [.read])
            app.publishAuthenticatorFactory = { _ in readOnly }
            try await app.test(.PUT, "acme/probe/1.0.0", headers: ["Authorization": "Bearer good"]) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
            let calls = await readOnly.calls
            XCTAssertEqual(calls, 1)
        }
    }

    func testCounterFailureIsSafe503AndProductionRequiresRedis() async throws {
        let app = try await Application.make(.testing)
        do {
            app.middleware.use(ProblemErrorMiddleware())
            app.middleware.use(RegistryRateLimitMiddleware(settings: .init()) { _, _, _, _ in
                throw NSError(domain: "PRIVATE_TEST_SECRET", code: 1)
            })
            app.get(":scope", "probe") { _ in HTTPStatus.ok }
            try await app.test(.GET, "acme/probe") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
                XCTAssertFalse(res.body.string.contains("PRIVATE_TEST_SECRET"))
                XCTAssertEqual(res.headers.first(name: "Cache-Control"), "no-store")
                XCTAssertTrue(res.headers.first(name: "Vary")?.contains("Authorization") == true)
            }
            try await app.asyncShutdown()
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        let production = try await Application.make(.production)
        XCTAssertThrowsError(try configureRegistryRateLimiting(production))
        try await production.asyncShutdown()
    }

    func testDatabaseOnlyConfigurationDoesNotRegisterHTTPRoutes() async throws {
        let app = try await Application.make(.testing)
        do {
            try await configure(app, servingHTTP: false)
            XCTAssertTrue(app.routes.all.isEmpty)
            try await app.asyncShutdown()
        } catch {
            try await app.asyncShutdown()
            throw error
        }
    }

    func testMemoryCounterHasExactWindowBoundariesAndBoundedCapacity() async {
        let counter = MemoryRateLimitCounter(capacity: 2)
        let first = await counter.retryAfter(key: "a", limit: 1, window: 60, now: 1)
        let denied = await counter.retryAfter(key: "a", limit: 1, window: 60, now: 1.1)
        let second = await counter.retryAfter(key: "b", limit: 1, window: 60, now: 1)
        let full = await counter.retryAfter(key: "c", limit: 1, window: 60, now: 2)
        let reset = await counter.retryAfter(key: "c", limit: 1, window: 60, now: 61)
        XCTAssertEqual(first, 0)
        XCTAssertEqual(denied, 60)
        XCTAssertEqual(second, 0)
        XCTAssertEqual(full, 59)
        XCTAssertEqual(reset, 0)
    }

    func testConcurrentMemoryRequestsCannotExceedLimit() async {
        let counter = MemoryRateLimitCounter()
        let allowed = await withTaskGroup(of: Int.self, returning: Int.self) { group in
            for _ in 0..<100 {
                group.addTask { await counter.retryAfter(key: "shared", limit: 7, window: 60, now: 1) == 0 ? 1 : 0 }
            }
            var sum = 0
            for await result in group { sum += result }
            return sum
        }
        XCTAssertEqual(allowed, 7)
    }

    func testRedisCounterIsAtomicAndDeniedRequestsDoNotIncrement() async throws {
        guard Environment.get("RUN_REDIS_INTEGRATION_TESTS") == "1", let url = Environment.get("REDIS_TEST_URL") else {
            throw XCTSkip("전용 Redis 통합 환경이 필요합니다.")
        }
        let app = try await Application.make(.testing)
        let key = "swr:rate-limit:test:\(UUID().uuidString)"
        var client: RedisTestClient?
        do {
            let connection = try await RedisConnection.make(configuration: .init(url: url), boundEventLoop: app.eventLoopGroup.next()).get()
            let activeClient = RedisTestClient(connection: connection)
            client = activeClient
            // Lua의 동시 원자성을 실제 연결에서 확인한다. 앱의 풀 대기열 용량과는 별도 검증이다.
            let allowed = try await withThrowingTaskGroup(of: Int.self, returning: Int.self) { group in
                for _ in 0..<100 {
                    group.addTask {
                        try await activeClient.consume(key: key, limit: 7, window: 60) == 0 ? 1 : 0
                    }
                }
                var sum = 0
                for try await result in group { sum += result }
                return sum
            }
            XCTAssertEqual(allowed, 7)
            let count = try await activeClient.count(key: key)
            XCTAssertEqual(count, 7)
            let shortened = try await activeClient.expire(key: key, seconds: 5)
            XCTAssertEqual(shortened, 1)
            let before = try await activeClient.ttl(key: key)
            let retry = try await activeClient.consume(key: key, limit: 7, window: 60)
            XCTAssertTrue((1...5).contains(retry))
            let after = try await activeClient.ttl(key: key)
            XCTAssertTrue((after ?? .max) <= (before ?? -1), "거부 요청은 만료를 연장하지 않아야 합니다.")
            let expired = try await activeClient.expire(key: key, seconds: 0)
            XCTAssertEqual(expired, 1)
            let reset = try await activeClient.consume(key: key, limit: 7, window: 60)
            XCTAssertEqual(reset, 0)
            let resetCount = try await activeClient.count(key: key)
            let resetTTL = try await activeClient.ttl(key: key)
            XCTAssertEqual(resetCount, 1)
            XCTAssertTrue((1...60).contains(resetTTL ?? -1))
            await activeClient.close(key: key)
            try await app.asyncShutdown()
        } catch {
            await client?.close(key: key)
            try await app.asyncShutdown()
            throw error
        }
    }
}
