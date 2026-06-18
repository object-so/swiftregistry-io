import Testing
@testable import RegistryCore

@Suite("PackageName")
struct PackageNameTests {
    @Test("유효한 이름을 소문자로 정규화한다(하이픈·언더스코어 허용)")
    func normalizes() throws {
        #expect(try PackageName("LinkedList").value == "linkedlist")
        #expect(try PackageName("swift-nio").value == "swift-nio")
        #expect(try PackageName("my_package").value == "my_package")
        #expect(try PackageName("a-b_c1").value == "a-b_c1")
    }

    @Test("100자는 허용하고 101자는 거부한다")
    func enforcesLengthBoundary() throws {
        let hundred = String(repeating: "a", count: 100)
        #expect(try PackageName(hundred).value == hundred)
        #expect(throws: PackageNameError.self) { _ = try PackageName(String(repeating: "a", count: 101)) }
    }

    @Test("구분자 제약(선두·말미·연속)과 허용 외 문자를 거부한다",
          arguments: ["", "-name", "name-", "_name", "name_", "na--me", "na__me", "na-_me", "na.me", "이름"])
    func rejectsInvalid(_ raw: String) {
        #expect(throws: PackageNameError.self) { _ = try PackageName(raw) }
    }

    @Test("대소문자만 다른 이름은 동일하다")
    func caseInsensitiveEquality() throws {
        #expect(try PackageName("LinkedList") == (try PackageName("linkedlist")))
    }
}
