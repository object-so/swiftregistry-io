import Foundation
import Testing
@testable import RegistryCore

@Suite("PackageIdentifier")
struct PackageIdentifierTests {
    @Test("scope.name을 파싱·정규화한다")
    func parses() throws {
        let id = try PackageIdentifier("Mona.LinkedList")
        #expect(id.scope.value == "mona")
        #expect(id.name.value == "linkedlist")
        #expect(id.value == "mona.linkedlist")
        #expect(id.description == "mona.linkedlist")
    }

    @Test("멤버 초기화와 문자열 파싱은 동일한 식별자를 만든다")
    func memberwiseMatchesParsed() throws {
        let parsed = try PackageIdentifier("apple.swift-nio")
        let composed = PackageIdentifier(scope: try Scope("apple"), name: try PackageName("swift-nio"))
        #expect(parsed == composed)
    }

    @Test("점이 정확히 1개가 아니면 형식 오류다",
          arguments: ["mona", "mona.linked.list", ".linkedlist", "mona.", "", "."])
    func rejectsBadFormat(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try PackageIdentifier(raw) }
    }

    @Test("scope/name 각각의 검증 오류를 전파한다")
    func propagatesComponentErrors() {
        #expect(throws: ScopeError.self) { _ = try PackageIdentifier("-bad.name") }
        #expect(throws: PackageNameError.self) { _ = try PackageIdentifier("scope.-bad") }
    }

    @Test("scope 우선, 그다음 name 순으로 정렬한다")
    func ordersByScopeThenName() throws {
        let ids = try [
            PackageIdentifier("b.a"),
            PackageIdentifier("a.b"),
            PackageIdentifier("a.a"),
        ].sorted()
        #expect(ids.map(\.value) == ["a.a", "a.b", "b.a"])
    }

    @Test("문자열로 Codable 라운드트립한다")
    func codableRoundTrip() throws {
        let id = try PackageIdentifier("mona.LinkedList")
        let data = try JSONEncoder().encode(id)
        #expect(String(data: data, encoding: .utf8) == "\"mona.linkedlist\"")
        #expect(try JSONDecoder().decode(PackageIdentifier.self, from: data) == id)
    }
}
