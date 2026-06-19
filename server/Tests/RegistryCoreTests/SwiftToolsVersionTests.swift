import Testing
@testable import RegistryCore

@Suite struct SwiftToolsVersionTests {
    @Test func parsesOneToThreeComponents() throws {
        #expect(try (SwiftToolsVersion("5").major, SwiftToolsVersion("5").minor, SwiftToolsVersion("5").patch) == (5, 0, 0))
        #expect(try (SwiftToolsVersion("5.9").major, SwiftToolsVersion("5.9").minor, SwiftToolsVersion("5.9").patch) == (5, 9, 0))
        #expect(try (SwiftToolsVersion("5.9.1").major, SwiftToolsVersion("5.9.1").minor, SwiftToolsVersion("5.9.1").patch) == (5, 9, 1))
        // zero-patch 선언("4.0")도 보존 파싱(저장은 verbatim, 비교는 (4,0,0)).
        #expect(try (SwiftToolsVersion("4.0").major, SwiftToolsVersion("4.0").minor) == (4, 0))
    }

    @Test func comparesNumericallyNotLexically() throws {
        #expect(try SwiftToolsVersion("5.9") < SwiftToolsVersion("5.10"))
        #expect(try SwiftToolsVersion("5.10") < SwiftToolsVersion("6.0"))
        #expect(try SwiftToolsVersion("5.9.1") > SwiftToolsVersion("5.9"))
        #expect(try SwiftToolsVersion("4") < SwiftToolsVersion("4.1"))
        // 컴포넌트가 같으면 동치("5.9" == "5.9.0", "4" == "4.0").
        #expect(try SwiftToolsVersion("5.9") == SwiftToolsVersion("5.9.0"))
        #expect(try SwiftToolsVersion("4") == SwiftToolsVersion("4.0"))
    }

    @Test func rejectsMalformed() {
        for bad in ["5.9.0.1", "5.x", "x.9", "05.9", "5.09", "", "5.", ".9", "5.9.", "-5.9", "5..9"] {
            #expect(throws: SwiftToolsVersionError.self) { try SwiftToolsVersion(bad) }
        }
    }
}
