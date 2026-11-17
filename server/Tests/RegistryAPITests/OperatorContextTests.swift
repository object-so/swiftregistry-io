import RegistryCore
@testable import RegistryAPI
import XCTVapor

final class OperatorContextTests: XCTestCase {
    func testWritesRequireOneMatchingOperatorSubjectAndReadsValidateAnySuppliedSubject() async throws {
        let app = try await Application.make(.testing)
        let actor = OperatorActor(id: UUID(), email: "operator@example.test", name: "Operator", roles: [.support])
        let calls = CSRFGuardTests.Calls()
        do {
            RegistryRouting.installProblemRenderer(app)
            let handler: @Sendable (Request) async throws -> HTTPStatus = { request in
                try OperatorContext.validate(request, actor: actor)
                await calls.hit()
                return .ok
            }
            app.get("probe", use: handler); app.post("probe", use: handler)
            let valid: HTTPHeaders = ["X-Operator-Account-ID": actor.id.uuidString]
            var duplicate = valid
            duplicate.add(name: "x-operator-account-id", value: actor.id.uuidString)
            let invalid: [HTTPHeaders] = [[:], ["X-Operator-Account-ID": UUID().uuidString],
                ["X-Operator-Account-ID": "malformed"], ["X-Account-User-ID": actor.id.uuidString], duplicate,
                ["X-Operator-Account-ID": actor.id.uuidString + "," + actor.id.uuidString]]
            for headers in invalid {
                try await app.test(.POST, "probe", headers: headers) { response async in XCTAssertEqual(response.status, .unauthorized) }
            }
            for headers: HTTPHeaders in [[:], valid] {
                try await app.test(.GET, "probe", headers: headers) { response async in XCTAssertEqual(response.status, .ok) }
            }
            try await app.test(.POST, "probe", headers: valid) { response async in XCTAssertEqual(response.status, .ok) }
            for headers: HTTPHeaders in [["X-Operator-Account-ID": UUID().uuidString], duplicate] {
                try await app.test(.GET, "probe", headers: headers) { response async in XCTAssertEqual(response.status, .unauthorized) }
            }
            let count = await calls.count
            XCTAssertEqual(count, 3)
            try await app.asyncShutdown()
        } catch { try? await app.asyncShutdown(); throw error }
    }
}
