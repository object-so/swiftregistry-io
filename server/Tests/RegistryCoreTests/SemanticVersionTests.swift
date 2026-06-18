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
        #expect(version.prerelease == [.alphanumeric("alpha"), .numeric(1)])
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
        #expect(version.prerelease == [.numeric(0)])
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

    @Test("build 메타데이터는 우선순위·동등성에 영향을 주지 않는다")
    func buildMetadataIgnoredInPrecedence() throws {
        let a = try SemanticVersion("1.0.0+build.1")
        let b = try SemanticVersion("1.0.0+build.2")
        #expect(a == b)
        #expect(!(a < b) && !(b < a))
        #expect(a.hashValue == b.hashValue)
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
