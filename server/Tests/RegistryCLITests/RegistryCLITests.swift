import XCTest
import RegistryCore

/// CLI 골격 단계 테스트. 본격적인 명령 파싱/동작 테스트는 Phase 5(CLI MVP)에서 추가한다.
/// 여기서는 `swiftregistry --version` 이 노출하는 버전 소스를 검증한다.
final class RegistryCLITests: XCTestCase {
    func testCLIVersionSource() {
        XCTAssertTrue(SwiftRegistry.version.hasPrefix("0."))
    }
}
