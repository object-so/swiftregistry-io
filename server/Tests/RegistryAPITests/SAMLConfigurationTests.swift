import Foundation
import Vapor
import XCTest
@testable import RegistryAPI

final class SAMLConfigurationTests: XCTestCase {
    func testConfiguredRegistryOriginIsUsedAndUnsafeOriginsAreRejected() async throws {
        let app = try await Application.make(.testing)
        do {
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!)
            app.registryBaseURL = "https://registry.fixture.invalid/"
            let request = Request(application: app, method: .GET, url: URI(path: "/"), on: app.eventLoopGroup.next())
            request.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")

            let urls = try SSOController().samlURLs(request)
            XCTAssertEqual(urls.entityID, "https://registry.fixture.invalid")
            XCTAssertEqual(urls.acs, "https://console.fixture.invalid/api/sso/saml/acs")

            for origin in ["http://registry.fixture.invalid", "https://registry.fixture.invalid/path", "https://registry.fixture.invalid?token=invalid"] {
                app.registryBaseURL = origin
                XCTAssertThrowsError(try SSOController().samlURLs(request))
            }
            app.registryBaseURL = "https://registry.fixture.invalid"
            request.headers.replaceOrAdd(name: .host, value: "other.fixture.invalid")
            let fixed = try SSOController().samlURLs(request)
            XCTAssertEqual(fixed.entityID, "https://registry.fixture.invalid")
            XCTAssertEqual(fixed.acs, "https://console.fixture.invalid/api/sso/saml/acs")

            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
                legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: Date().addingTimeInterval(300))
            XCTAssertThrowsError(try SSOController().samlURLs(request))
            try await app.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
    }
}
