import XCTVapor
@testable import RegistryAPI

final class DashboardHostMigrationTests: XCTestCase {
    func testLegacyHostRejectsOrganizationResourceReads() async throws {
        let app = try await Application.make(.testing)
        do {
            let deadline = Date(timeIntervalSince1970: 2_000_000_000)
            let origins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
                legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: deadline)
            app.middleware.use(LegacyDashboardMiddleware(origins: origins, clock: { deadline.addingTimeInterval(-1) }), at: .beginning)
            let calls = CSRFGuardTests.Calls()
            app.get("api", "orgs", ":id", "members") { _ async -> HTTPStatus in await calls.hit(); return .ok }
            app.get("api", "orgs", ":id", "billing", "authorize") { _ async -> HTTPStatus in await calls.hit(); return .ok }
            app.get("api", "auth", "me") { _ -> HTTPStatus in .ok }
            let org = "api/orgs/\(UUID())"
            let paths = ["\(org)/members", "\(org)/billing/authorize"]
            let legacy: HTTPHeaders = ["Host": "app.fixture.invalid"]
            for path in paths {
                try await app.test(.GET, path, headers: legacy, afterResponse: { res async in
                    XCTAssertEqual(res.status, .conflict)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "no-store")
                    XCTAssertTrue(res.headers[.vary].contains("Cookie"))
                })
            }
            let count = await calls.count
            XCTAssertEqual(count, 0)
            try await app.test(.GET, "api/auth/me", headers: legacy, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            for path in paths {
                try await app.test(.GET, path, headers: ["Host": "console.fixture.invalid"], afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
        } catch {
            try await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    func testLegacyOriginCannotUseThePrimaryHostToBypassRecoveryRestrictions() async throws {
        let app = try await Application.make(.testing)
        let deadline = Date(timeIntervalSince1970: 2_000_000_000)
        let origins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
            legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: deadline)
        app.middleware.use(DashboardCORSMiddleware(origins: ["https://console.fixture.invalid", "https://app.fixture.invalid"]), at: .beginning)
        app.middleware.use(LegacyDashboardMiddleware(origins: origins, clock: { deadline.addingTimeInterval(-1) }), at: .beginning)
        app.post("api", "auth", "login") { _ -> HTTPStatus in .noContent }
        app.post("api", "orgs") { _ -> HTTPStatus in .noContent }
        app.post("api", "sso", "saml", "acs") { _ -> HTTPStatus in .noContent }
        do {
            for path in ["api/auth/login", "api/orgs"] {
                try await app.test(.POST, path, headers: ["Host": "console.fixture.invalid", "Origin": "https://app.fixture.invalid"], afterResponse: { response async in
                    XCTAssertEqual(response.status, .conflict)
                    XCTAssertNil(response.headers.first(name: .accessControlAllowOrigin))
                    XCTAssertNil(response.headers.first(name: .setCookie))
                })
            }
            try await app.test(.POST, "api/auth/login", headers: ["Host": "app.fixture.invalid", "Origin": "https://app.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .noContent)
            })
            try await app.test(.POST, "api/auth/login", headers: ["Host": "app.fixture.invalid", "Origin": "https://console.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .conflict)
            })
            try await app.test(.POST, "api/sso/saml/acs", headers: ["Host": "app.fixture.invalid", "Origin": "https://idp.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .noContent)
            })
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testConfigurationValidatesOriginsAndRequiresAnExplicitLegacyDeadline() throws {
        let base = ["APP_ORIGIN": "https://console.fixture.invalid"]
        let primary = try DashboardOrigins.configured(environment: { base[$0] }, production: true)
        XCTAssertEqual(primary?.primary.absoluteString, "https://console.fixture.invalid")
        XCTAssertNil(try DashboardOrigins.configured(environment: { _ in nil }, production: true))
        let enabled = base.merging(["LEGACY_APP_ORIGIN": "https://app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T00:00:00Z"]) { _, new in new }
        let configured = try DashboardOrigins.configured(environment: { enabled[$0] }, production: true)
        XCTAssertEqual(configured?.legacy?.absoluteString, "https://app.fixture.invalid")
        XCTAssertEqual(configured?.legacyUntil?.timeIntervalSince1970, 1_893_456_000)
        for extra in [
            ["LEGACY_APP_ORIGIN": "https://app.fixture.invalid"],
            ["LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T00:00:00Z"],
            ["LEGACY_APP_ORIGIN": "https://app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "not-a-date"],
            ["LEGACY_APP_ORIGIN": "https://app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T00:00:00.000Z"],
            ["LEGACY_APP_ORIGIN": "https://app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T09:00:00+09:00"],
            ["LEGACY_APP_ORIGIN": "https://user:secret@app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T00:00:00Z"],
            ["LEGACY_APP_ORIGIN": "http://app.fixture.invalid", "LEGACY_APP_ORIGIN_UNTIL": "2030-01-01T00:00:00Z"],
        ] {
            let values = base.merging(extra) { _, new in new }
            XCTAssertThrowsError(try DashboardOrigins.configured(environment: { values[$0] }, production: true))
        }
    }

    func testLegacyBoundaryDoesNotGrantBusinessWritesOrNewPasskeys() async throws {
        let app = try await Application.make(.testing)
        let deadline = Date(timeIntervalSince1970: 2_000_000_000)
        let origins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
            legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: deadline)
        app.middleware.use(LegacyDashboardMiddleware(origins: origins, clock: { deadline.addingTimeInterval(-1) }))
        app.post("api", "auth", "login") { _ -> HTTPStatus in .noContent }
        app.post("api", "account", "passkeys", "options") { _ -> HTTPStatus in .noContent }
        app.post("api", "orgs") { _ -> HTTPStatus in .noContent }
        do {
            try await app.test(.POST, "api/auth/login", headers: ["Host": "app.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .noContent)
            })
            try await app.test(.POST, "api/auth/login", headers: ["Host": "app.fixture.invalid:444"], afterResponse: { response async in
                XCTAssertEqual(response.status, .conflict)
            })
            for path in ["api/orgs", "api/account/passkeys/options"] {
                try await app.test(.POST, path, headers: ["Host": "app.fixture.invalid"], afterResponse: { response async in
                    XCTAssertEqual(response.status, .conflict)
                    XCTAssertEqual(response.headers.first(name: .cacheControl), "no-store")
                    XCTAssertNil(response.headers.first(name: .setCookie))
                })
                try await app.test(.POST, path, headers: ["Host": "console.fixture.invalid"], afterResponse: { response async in
                    XCTAssertEqual(response.status, .noContent)
                })
            }
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testPasskeyAndOIDCUseTheConfiguredRequestHostWithoutForwardedHostTrust() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
            legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: Date().addingTimeInterval(3600))
        app.get("probe") { request -> String in try SSOController().redirectURI(request) }
        app.get("registration") { request -> String in try PasskeyController().configuration(request, registering: true).0 }
        do {
            for (host, origin) in [("console.fixture.invalid", "https://console.fixture.invalid"), ("app.fixture.invalid", "https://app.fixture.invalid")] {
                try await app.test(.GET, "probe", headers: ["Host": host, "X-Forwarded-Host": "attacker.invalid"], afterResponse: { response async in
                    XCTAssertEqual(response.status, .ok)
                    XCTAssertEqual(response.body.string, origin + "/api/sso/callback")
                })
            }
            try await app.test(.GET, "registration", headers: ["Host": "app.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .conflict)
            })
            try await app.test(.GET, "registration", headers: ["Host": "console.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .ok)
                XCTAssertEqual(response.body.string, "https://console.fixture.invalid")
            })
            try await app.test(.GET, "probe", headers: ["Host": "api:8080", "X-Forwarded-Host": "console.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .forbidden)
            })
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testExpiredLegacyLoginFailsWithoutBlockingPrimaryLogin() async throws {
        let app = try await Application.make(.testing)
        let deadline = Date(timeIntervalSince1970: 2_000_000_000)
        let origins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
            legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: deadline)
        app.middleware.use(LegacyDashboardMiddleware(origins: origins, clock: { deadline }))
        app.post("api", "auth", "login") { _ -> HTTPStatus in .noContent }
        do {
            for (host, expected) in [("app.fixture.invalid", HTTPStatus.conflict), ("app.fixture.invalid:444", HTTPStatus.conflict), ("console.fixture.invalid", HTTPStatus.noContent)] {
                try await app.test(.POST, "api/auth/login", headers: ["Host": host], afterResponse: { response async in
                    XCTAssertEqual(response.status, expected)
                })
            }
            try await app.test(.POST, "%61pi/auth/login", headers: ["Host": "app.fixture.invalid"], afterResponse: { response async in
                XCTAssertEqual(response.status, .conflict)
            })
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
