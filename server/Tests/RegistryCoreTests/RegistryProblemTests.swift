import Foundation
import Testing
@testable import RegistryCore

@Suite("RegistryProblem & RegistryReadError")
struct RegistryProblemTests {
    @Test("팩토리가 올바른 상태 코드를 설정한다")
    func factoriesSetStatus() {
        #expect(RegistryProblem.badRequest().status == 400)
        #expect(RegistryProblem.notFound().status == 404)
        #expect(RegistryProblem.notAcceptable().status == 406)
        #expect(RegistryProblem.gone().status == 410)
        #expect(RegistryProblem.unsupportedMediaType().status == 415)
        #expect(RegistryProblem.rangeNotSatisfiable().status == 416)
        #expect(RegistryProblem.internalServerError().status == 500)
    }

    @Test("도메인 오류가 RFC 9457 problem으로 매핑된다")
    func readErrorMapsToProblem() {
        #expect(RegistryReadError.invalidScope.problem.status == 400)
        #expect(RegistryReadError.packageNotFound.problem.status == 404)
        #expect(RegistryReadError.versionNotFound.problem.status == 404)
        #expect(RegistryReadError.releaseGone.problem.status == 410)
        #expect(RegistryReadError.identifierNotFound.problem.status == 404)
        #expect(RegistryReadError.missingURLParameter.problem.status == 400)
    }

    @Test("nil 멤버는 인코딩에서 생략되고 라운드트립한다")
    func codableOmitsNilAndRoundTrips() throws {
        let problem = RegistryProblem.notFound(detail: "없음", instance: "/demo/example")
        let data = try JSONEncoder().encode(problem)
        let json = String(data: data, encoding: .utf8)!
        #expect(json.contains("\"status\":404"))
        #expect(json.contains("\"detail\":\"없음\""))
        let decoded = try JSONDecoder().decode(RegistryProblem.self, from: data)
        #expect(decoded == problem)
        #expect(decoded.instance == "/demo/example")

        // detail/instance 없으면 키 자체가 빠진다.
        let bare = RegistryProblem.badRequest()
        let bareJSON = String(data: try JSONEncoder().encode(bare), encoding: .utf8)!
        #expect(!bareJSON.contains("detail"))
        #expect(!bareJSON.contains("instance"))
    }
}
