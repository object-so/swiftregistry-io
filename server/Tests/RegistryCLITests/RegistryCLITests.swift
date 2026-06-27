import XCTest
import Foundation
import RegistryCore

/// CLI 골격 단계 테스트. 본격적인 명령 파싱/동작 테스트는 Phase 5 후속 이슈(#59~#63)에서 추가한다.
/// 여기서는 `--version` 버전 소스와, `--help`가 Phase 5 개발자 하위 명령을 나열함을 검증한다(#55 골격).
final class RegistryCLITests: XCTestCase {
    func testCLIVersionSource() {
        XCTAssertTrue(SwiftRegistry.version.hasPrefix("0."))
    }

    /// `swiftregistry --help`가 Phase 5 개발자 하위 명령(setup/doctor/analyze/resolve-test)을 나열하는지
    /// 빌드된 바이너리를 서브프로세스로 실행해 검증한다(executable 타깃을 import하지 않고 실제 CLI 표면을 본다).
    func testHelpListsPhase5Subcommands() throws {
        let binary = Self.productsDirectory.appendingPathComponent("swiftregistry")
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--help"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

        for sub in ["setup", "doctor", "analyze", "resolve-test"] {
            XCTAssertTrue(output.contains(sub), "swiftregistry --help는 '\(sub)' 하위 명령을 나열해야 한다.\n--- help ---\n\(output)")
        }
        // 기존 서버/자격증명 명령도 함께 노출되는지(회귀 방지).
        XCTAssertTrue(output.contains("serve"))
        XCTAssertTrue(output.contains("login"))
    }

    /// 빌드 산출물 디렉터리(`swiftregistry` 바이너리가 있는 곳). XCTest 표준 패턴.
    private static var productsDirectory: URL {
        #if os(macOS)
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        fatalError("빌드 산출물 디렉터리를 찾을 수 없습니다(.xctest 번들 부재).")
        #else
        return Bundle.main.bundleURL
        #endif
    }
}
