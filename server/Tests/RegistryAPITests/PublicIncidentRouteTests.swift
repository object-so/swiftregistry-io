import Foundation
import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class PublicIncidentRouteTests: XCTestCase {
    private func withApp(_ snapshot: PublicIncidentSnapshot, _ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.get("healthz") { _ in "ok" }
            try app.register(collection: PublicIncidentController(snapshot: snapshot))
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testEmptyHistoryIsExplicitAndNotCached() async throws {
        let snapshot = PublicIncidentSnapshot(data: Data(#"{"incidents":[]}"#.utf8))
        try await withApp(snapshot) { app in
            try await app.test(.GET, "api/status/incidents") { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "no-store")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                let json = try JSONSerialization.jsonObject(with: Data(buffer: res.body)) as? [String: Any]
                XCTAssertEqual((json?["incidents"] as? [Any])?.count, 0)
            }
        }
    }

    func testUnavailableHistoryIsFixed503WithoutBreakingHealth() async throws {
        let snapshot = PublicIncidentSnapshot(data: Data("synthetic-private-resource-error".utf8))
        try await withApp(snapshot) { app in
            for path in ["api/status/incidents", "api/status/incidents/unknown"] {
                try await app.test(.GET, path) { res async in
                    XCTAssertEqual(res.status, .serviceUnavailable)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "no-store")
                    XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                    XCTAssertFalse(res.body.string.contains("synthetic-private-resource-error"))
                    let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                    XCTAssertEqual(problem?.type, "about:blank")
                }
            }
            try await app.test(.GET, "healthz") { res async in XCTAssertEqual(res.status, .ok) }
        }
    }

    func testUnknownIDsRemain404() async throws {
        let snapshot = PublicIncidentSnapshot(data: Data(#"{"incidents":[]}"#.utf8))
        try await withApp(snapshot) { app in
            for id in ["unknown", "Uppercase", "bad%2Fid", "bad%25id"] {
                try await app.test(.GET, "api/status/incidents/\(id)") { res async in
                    XCTAssertEqual(res.status, .notFound)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "no-store")
                    XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                    XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                    let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                    XCTAssertEqual(problem?.type, "tag:swiftregistry.io,2026-10-16:registry-resource-not-found")
                    XCTAssertEqual(problem?.status, 404)
                }
            }
            try await app.test(.GET, "api/status/incidents/unknown/nested") { res async in
                XCTAssertEqual(res.status, .notFound)
                let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                XCTAssertEqual(problem?.type, "about:blank")
            }
        }
    }

    func testListAndDetailUseSameValidatedPublicRecord() async throws {
        let text = ["ko": "<script>synthetic fixture</script>", "en": "Fixture", "ja": "Fixture"]
        let record: [String: Any] = ["id": "fixture-1", "title": text, "severity": "degraded", "affected": ["cdn"],
                                   "startedAt": "2026-10-16T01:00:00Z", "updates": [
                                       ["at": "2026-10-16T01:00:00Z", "status": "investigating", "text": text],
                                   ], "privatePublicationRecord": "synthetic-private-record"]
        let snapshot = PublicIncidentSnapshot(data: try JSONSerialization.data(withJSONObject: ["incidents": [record]]))
        try await withApp(snapshot) { app in
            var listed: NSDictionary?
            try await app.test(.GET, "api/status/incidents") { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(buffer: res.body)) as? [String: Any])
                listed = (json["incidents"] as? [NSDictionary])?.first
            }
            try await app.test(.GET, "api/status/incidents/fixture-1") { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.headers.first(name: .contentType)?.hasPrefix("application/json") == true)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "no-store")
                XCTAssertFalse(res.body.string.contains("synthetic-private-record"))
                let detail = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(buffer: res.body)) as? NSDictionary)
                XCTAssertEqual(detail, listed)
                XCTAssertEqual((detail["title"] as? [String: String])?["ko"], text["ko"])
            }
        }
    }
}
