import RegistryCore
import XCTVapor
@testable import RegistryAPI

final class TrustedPublishingKeysTests: XCTestCase {
    private actor Responses {
        let snapshots: [[OIDCJWK]]
        var requests = 0
        init(_ snapshots: [[OIDCJWK]]) { self.snapshots = snapshots }

        func send(_ url: String, _ form: [String: String]?, _ authorization: String?) throws -> Data {
            XCTAssertEqual(url, GitHubTrustedPublishing.keysURL)
            XCTAssertNil(form)
            XCTAssertNil(authorization)
            requests += 1
            return try JSONEncoder().encode(OIDCJWKS(keys: snapshots[min(requests - 1, snapshots.count - 1)]))
        }
    }

    func testTrustedPublishingKeysReuseKnownKeysAndBoundUnknownKeyRefreshes() async throws {
        let first = OIDCJWK(kty: "RSA", kid: "first")
        let second = OIDCJWK(kty: "RSA", kid: "second")
        let responses = Responses([[first], [second]])
        let keys = GitHubPublishingKeys(transport: OIDCTransport { try await responses.send($0, $1, $2) })
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let initial = try await keys.keys(for: "first", now: { now })
        XCTAssertEqual(initial.map(\.kid), ["first"])
        do {
            _ = try await keys.keys(for: "unrecognized", now: { now.addingTimeInterval(1) })
            XCTFail("Unknown key survived the cache cooldown")
        } catch GitHubPublishingKeys.Failure.unknownKey {}
        let before = await responses.requests
        XCTAssertEqual(before, 1)

        let rotated = try await keys.keys(for: "second", now: { now.addingTimeInterval(16) })
        XCTAssertEqual(rotated.map(\.kid), ["second"])
        _ = try await keys.keys(for: "second", now: { now.addingTimeInterval(17) })
        let after = await responses.requests
        XCTAssertEqual(after, 2)
    }

    func testTrustedPublishingConfigurationHonorsDisabledAndNoOutbound() async throws {
        let app = try await Application.make(.testing)
        configureTrustedPublishing(app, enabled: false, noOutbound: false)
        XCTAssertNil(app.trustedPublishingKeys)
        configureTrustedPublishing(app, enabled: true, noOutbound: true)
        XCTAssertNil(app.trustedPublishingKeys)
        try await app.asyncShutdown()
    }
}
