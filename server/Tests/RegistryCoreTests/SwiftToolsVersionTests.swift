import Testing
@testable import RegistryCore

@Suite struct SwiftToolsVersionTests {
    @Test func parsesMajorMinorAndPatch() throws {
        #expect(try (SwiftToolsVersion("5.9").major, SwiftToolsVersion("5.9").minor, SwiftToolsVersion("5.9").patch) == (5, 9, 0))
        #expect(try (SwiftToolsVersion("5.9.1").major, SwiftToolsVersion("5.9.1").minor, SwiftToolsVersion("5.9.1").patch) == (5, 9, 1))
        // zero-patch 선언("4.0")도 보존 파싱(저장은 verbatim, 비교는 (4,0,0)).
        #expect(try (SwiftToolsVersion("4.0").major, SwiftToolsVersion("4.0").minor) == (4, 0))
    }

    @Test func comparesNumericallyNotLexically() throws {
        #expect(try SwiftToolsVersion("5.9") < SwiftToolsVersion("5.10"))
        #expect(try SwiftToolsVersion("5.10") < SwiftToolsVersion("6.0"))
        #expect(try SwiftToolsVersion("5.9.1") > SwiftToolsVersion("5.9"))
        // 컴포넌트가 같으면 동치("5.9" == "5.9.0").
        #expect(try SwiftToolsVersion("5.9") == SwiftToolsVersion("5.9.0"))
    }

    @Test func rejectsMalformedIncludingBareMajor() {
        // 선언값은 최소 major.minor — bare major("5"/"4")는 무효(파일명 토큰에서만 유효).
        for bad in ["5", "4", "5.9.0.1", "5.x", "x.9", "05.9", "5.09", "", "5.", ".9", "5.9.", "-5.9", "5..9"] {
            #expect(throws: SwiftToolsVersionError.self) { try SwiftToolsVersion(bad) }
        }
    }

    @Test func extractsDeclaredTokenAnchoredToLeadingDirective() {
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "// swift-tools-version:5.9\nimport X\n") == "5.9")
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "//swift-tools-version: 4.0\n") == "4.0")
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "// SWIFT-TOOLS-VERSION:5.10.1\n") == "5.10.1")
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "  \t// swift-tools-version:6.0\n") == "6.0")  // 선두 공백 허용
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "import PackageDescription\n") == nil)
        // 줄 중간 등장은 디렉티브가 아니다(앵커링).
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "import X // swift-tools-version:5.9\n") == nil)
        // 토큰 뒤 잘못된 접미사는 거부(구분자 EOL·공백·`;`만 허용).
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "// swift-tools-version:5.9abc\n") == nil)
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "// swift-tools-version:5.9;\n") == "5.9")
        #expect(SwiftToolsVersion.declaredToken(inFirstLineOf: "// swift-tools-version:5.9 \n") == "5.9")
    }

    @Test func parsesFilenameTokenAllowingBareMajor() {
        #expect(SwiftToolsVersion.fromFilenameToken("4") == (try? SwiftToolsVersion("4.0")))   // bare major = X.0
        #expect(SwiftToolsVersion.fromFilenameToken("5.9") == (try? SwiftToolsVersion("5.9")))
        #expect(SwiftToolsVersion.fromFilenameToken("5.9.1") == (try? SwiftToolsVersion("5.9.1")))
        #expect(SwiftToolsVersion.fromFilenameToken("5.9.0.1") == nil)
        #expect(SwiftToolsVersion.fromFilenameToken("x") == nil)
        #expect(SwiftToolsVersion.fromFilenameToken("") == nil)
    }
}
