import XCTVapor
@testable import RegistryAPI

final class HealthTests: XCTestCase {
    /// /healthz 는 의존성(DB/Redis/S3) 없이 200을 반환해야 한다.
    func testHealthzReturns200() async throws {
        let app = try await Application.make(.testing)
        do {
            try await configure(app)
            try await app.test(.GET, "healthz") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertContains(res.body.string, "\"status\"")
            }
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
