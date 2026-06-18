import Foundation
import Testing
@testable import RegistryCore

@Suite("Scope")
struct ScopeTests {
    @Test("유효한 스코프를 소문자로 정규화한다")
    func normalizesToLowercase() throws {
        #expect(try Scope("Mona").value == "mona")
        #expect(try Scope("apple-swift").value == "apple-swift")
        #expect(try Scope("a").value == "a")
        #expect(try Scope("a1b2").value == "a1b2")
    }

    @Test("39자는 허용하고 40자는 거부한다")
    func enforcesLengthBoundary() throws {
        let thirtyNine = String(repeating: "a", count: 39)
        #expect(try Scope(thirtyNine).value == thirtyNine)
        #expect(throws: ScopeError.self) { _ = try Scope(String(repeating: "a", count: 40)) }
    }

    @Test("하이픈 제약(선두·말미·연속)과 빈 문자열·허용 외 문자를 거부한다",
          arguments: ["", "-mona", "mona-", "mo--na", "mo_na", "mo.na", "모나", "a b"])
    func rejectsInvalid(_ raw: String) {
        #expect(throws: ScopeError.self) { _ = try Scope(raw) }
    }

    @Test("대소문자만 다른 스코프는 동일하다")
    func caseInsensitiveEquality() throws {
        #expect(try Scope("MONA") == (try Scope("mona")))
    }

    @Test("문자열로 Codable 라운드트립한다")
    func codableRoundTrip() throws {
        let scope = try Scope("apple-swift")
        let data = try JSONEncoder().encode(scope)
        #expect(String(data: data, encoding: .utf8) == "\"apple-swift\"")
        #expect(try JSONDecoder().decode(Scope.self, from: data) == scope)
    }
}
