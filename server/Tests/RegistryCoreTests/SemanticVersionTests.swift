import Foundation
import Testing
@testable import RegistryCore

@Suite("SemanticVersion")
struct SemanticVersionTests {
    @Test("코어·prerelease·build를 파싱한다")
    func parsesAllParts() throws {
        let version = try SemanticVersion("1.2.3-alpha.1+build.7")
        #expect(version.major == 1)
        #expect(version.minor == 2)
        #expect(version.patch == 3)
        #expect(version.prerelease == [.alphanumeric("alpha"), .numeric("1")])
        #expect(version.buildMetadata == ["build", "7"])
        #expect(version.description == "1.2.3-alpha.1+build.7")
    }

    @Test("정식 릴리스를 파싱한다")
    func parsesRelease() throws {
        let version = try SemanticVersion("0.1.0")
        #expect(version.prerelease.isEmpty)
        #expect(version.buildMetadata.isEmpty)
        #expect(version.description == "0.1.0")
    }

    @Test("유효하지 않은 문자열을 거부한다",
          arguments: ["1.2", "1.2.3.4", "01.2.3", "1.02.3", "v1.2.3", "1.2.x",
                      "1.2.3-", "1.2.3-..", "1.2.3-01", "1.2.3-béta", "1.2.3+", ""])
    func rejectsInvalid(_ raw: String) {
        #expect(throws: SemanticVersionError.self) { _ = try SemanticVersion(raw) }
    }

    @Test("선행 0 없는 수치 prerelease는 허용한다")
    func allowsZeroNumericIdentifier() throws {
        let version = try SemanticVersion("1.0.0-0")
        #expect(version.prerelease == [.numeric("0")])
    }

    @Test("Int.max를 넘는 수치 식별자도 임의정밀도로 파싱·비교한다")
    func handlesOversizedNumericIdentifiers() throws {
        let big = try SemanticVersion("1.0.0-99999999999999999999")
        #expect(big.prerelease == [.numeric("99999999999999999999")])
        // 수치 비교는 사전식이 아니라 크기 순(2 < 10).
        #expect(try SemanticVersion("1.0.0-2") < (try SemanticVersion("1.0.0-10")))
        #expect(try SemanticVersion("1.0.0-9") < (try SemanticVersion("1.0.0-99999999999999999999")))
    }

    @Test("멤버 초기화는 SemVer 불변식을 강제한다")
    func memberwiseInitValidates() throws {
        let version = try SemanticVersion(major: 1, minor: 2, patch: 3, prerelease: [.alphanumeric("rc"), .numeric("1")])
        #expect(version.description == "1.2.3-rc.1")
        #expect(throws: SemanticVersionError.self) { _ = try SemanticVersion(major: -1, minor: 0, patch: 0) }
        #expect(throws: SemanticVersionError.self) { _ = try SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: [.alphanumeric("bad+id")]) }
        #expect(throws: SemanticVersionError.self) { _ = try SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: [.numeric("01")]) }
        #expect(throws: SemanticVersionError.self) { _ = try SemanticVersion(major: 1, minor: 0, patch: 0, buildMetadata: ["bad+id"]) }
    }

    @Test("코어 우선순위로 비교한다")
    func comparesCore() throws {
        #expect(try SemanticVersion("1.0.0") < (try SemanticVersion("2.0.0")))
        #expect(try SemanticVersion("1.2.0") < (try SemanticVersion("1.10.0")))
        #expect(try SemanticVersion("1.2.3") < (try SemanticVersion("1.2.4")))
    }

    @Test("prerelease는 같은 코어의 정식 릴리스보다 낮다")
    func prereleaseLowerThanRelease() throws {
        #expect(try SemanticVersion("1.0.0-rc.1") < (try SemanticVersion("1.0.0")))
    }

    @Test("SemVer 명세의 prerelease 우선순위 순서를 따른다")
    func semverSpecPrecedence() throws {
        // semver.org §11 예시.
        let ascending = try [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0",
        ].map { try SemanticVersion($0) }

        for index in 1..<ascending.count {
            #expect(ascending[index - 1] < ascending[index],
                    "\(ascending[index - 1]) < \(ascending[index]) 이어야 합니다")
        }
    }

    @Test("정렬은 우선순위를 따른다")
    func sortsByPrecedence() throws {
        let sorted = try ["1.0.0", "1.0.0-alpha", "0.9.9", "1.0.0-beta", "2.0.0"]
            .map { try SemanticVersion($0) }
            .sorted()
        #expect(sorted.map(\.description) == ["0.9.9", "1.0.0-alpha", "1.0.0-beta", "1.0.0", "2.0.0"])
    }

    @Test("build 메타데이터는 우선순위·동등성에서 무시되고 description에만 보존된다")
    func buildMetadataIgnoredButPreserved() throws {
        let a = try SemanticVersion("1.0.0+ios")
        let b = try SemanticVersion("1.0.0+linux")
        // SemVer 우선순위 동일 → 동등(==·<·hash 모두 build 무시), Comparable 전순서 일관.
        #expect(a == b)
        #expect(!(a < b) && !(b < a))
        #expect(Set([a, b]).count == 1)
        // 그러나 데이터로는 보존(build 변형 구분이 필요하면 description 사용).
        #expect(a.description == "1.0.0+ios")
        #expect(b.description == "1.0.0+linux")
        #expect(a.buildMetadata == ["ios"])
    }

    @Test("문자열로 Codable 라운드트립한다")
    func codableRoundTrip() throws {
        let version = try SemanticVersion("1.2.3-rc.1+abc")
        let data = try JSONEncoder().encode(version)
        #expect(String(data: data, encoding: .utf8) == "\"1.2.3-rc.1+abc\"")
        let decoded = try JSONDecoder().decode(SemanticVersion.self, from: data)
        #expect(decoded == version)
        #expect(decoded.buildMetadata == ["abc"])
    }
}
