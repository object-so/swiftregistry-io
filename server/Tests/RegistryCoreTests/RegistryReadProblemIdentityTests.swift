import Foundation
import Testing
@testable import RegistryCore

@Suite("Registry read problem identities")
struct RegistryReadProblemIdentityTests {
    @Test(arguments: [RegistryReadError.invalidScope, .invalidName, .invalidVersion, .missingURLParameter, .invalidURL])
    func invalidRequest(_ error: RegistryReadError) {
        #expect(error.problem.type == "tag:swiftregistry.io,2026-10-16:registry-invalid-request")
        #expect(error.problem.status == 400)
        #expect(error.problem.title == "Bad Request")
    }

    @Test(arguments: [RegistryReadError.packageNotFound, .versionNotFound, .artifactNotFound, .manifestNotFound, .identifierNotFound])
    func missingResource(_ error: RegistryReadError) {
        #expect(error.problem.type == "tag:swiftregistry.io,2026-10-16:registry-resource-not-found")
        #expect(error.problem.status == 404)
        #expect(error.problem.title == "Not Found")
    }

    @Test
    func goneRemainsDistinct() {
        #expect(RegistryReadError.releaseGone.problem.type == "tag:swiftregistry.io,2026-10-16:registry-release-gone")
        #expect(RegistryReadError.releaseGone.problem.status == 410)
        #expect(RegistryReadError.releaseGone.problem.title == "Gone")
    }

    @Test
    func genericFactoriesRemainGeneric() {
        #expect(RegistryProblem.notFound().type == "about:blank")
        #expect(RegistryProblem.badRequest().type == "about:blank")
        #expect(RegistryProblem.gone().type == "about:blank")
    }

    @Test(arguments: [RegistryReadError.invalidVersion, .packageNotFound, .releaseGone])
    func legacyShapeDecodes(_ error: RegistryReadError) throws {
        struct LegacyProblem: Decodable {
            let type: String
            let title: String
            let status: Int
            let detail: String?
            let instance: String?
        }
        let problem = error.problem
        let data = try JSONEncoder().encode(problem)
        let old = try JSONDecoder().decode(LegacyProblem.self, from: data)
        #expect(old.type == problem.type)
        #expect(old.title == problem.title)
        #expect(old.status == problem.status)
        #expect(old.detail == problem.detail)
        #expect(old.instance == nil)
        let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(fields.keys) == ["type", "title", "status", "detail"])
    }
}
