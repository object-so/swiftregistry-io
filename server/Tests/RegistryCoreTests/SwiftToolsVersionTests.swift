import Testing
@testable import RegistryCore

@Suite struct SwiftToolsVersionTests {
    @Test func parsesMajorMinor() throws {
        let v = try SwiftToolsVersion("5.9")
        #expect((v.major, v.minor, v.patch) == (5, 9, 0))
        #expect(v.description == "5.9")
    }

    @Test func canonicalizesZeroPatch() throws {
        // "5.9.0"은 정규형 "5.9"로 수렴(파일명·정렬·303 키 단일화).
        #expect(try SwiftToolsVersion("5.9.0").description == "5.9")
        #expect(try SwiftToolsVersion("5.9.1").description == "5.9.1")
    }

    @Test func comparesNumericallyNotLexically() throws {
        #expect(try SwiftToolsVersion("5.9") < SwiftToolsVersion("5.10"))
        #expect(try SwiftToolsVersion("5.10") < SwiftToolsVersion("6.0"))
        #expect(try SwiftToolsVersion("5.9.1") > SwiftToolsVersion("5.9"))
        // "5.9" == "5.9.0".
        #expect(try SwiftToolsVersion("5.9") == SwiftToolsVersion("5.9.0"))
    }

    @Test func rejectsMalformed() {
        for bad in ["5", "5.9.0.1", "5.x", "x.9", "05.9", "5.09", "", "5.", ".9", "5.9.", "-5.9"] {
            #expect(throws: SwiftToolsVersionError.self) { try SwiftToolsVersion(bad) }
        }
    }
}
