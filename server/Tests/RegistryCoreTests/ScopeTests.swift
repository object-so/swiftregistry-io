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
    @Test("루트 라우트와 겹치는 예약 스코프를 거부한다")
    func rejectsReservedScopes() throws {
        // 구문은 전부 유효하다 — 막는 이유가 문법이 아니라 **도달 가능성**임을 드러낸다.
        for reserved in Scope.reservedNames {
            #expect(throws: ScopeError.reserved(reserved)) { try Scope(reserved) }
        }
    }

    @Test("예약어는 대소문자를 바꿔도 거부한다")
    func rejectsReservedScopesCaseInsensitively() throws {
        // 스코프는 대소문자를 무시하므로 `API` 도 같은 라우트와 충돌한다. 정규형으로 판정하지
        // 않으면 대문자 표기가 검사를 우회해 **같은 결함이 그대로 남는다.**
        #expect(throws: ScopeError.reserved("api")) { try Scope("API") }
        #expect(throws: ScopeError.reserved("healthz")) { try Scope("HealthZ") }
    }

    @Test("예약어를 포함하되 같지는 않은 이름은 허용한다")
    func allowsNamesContainingReservedWords() throws {
        // 과잉 차단 대조군. 라우터 충돌은 **세그먼트 전체가 일치**할 때만 일어나므로
        // `api-tools` 는 막을 이유가 없다.
        #expect(try Scope("api-tools").value == "api-tools")
        #expect(try Scope("myapi").value == "myapi")
        #expect(try Scope("logins").value == "logins")
    }

}
