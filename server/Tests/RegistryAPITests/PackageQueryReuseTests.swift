import XCTest
import RegistryCore
import RegistryTestSupport

/// PR4 라우트 테스트가 의존할 전제를 미리 고정한다: 순수 ``InMemoryPackageQuery`` 스텁과
/// ``ReadFixtures``가 RegistryAPITests 타깃에서도 import·주입 가능해야 한다(DB 없는 CI에서 라우트
/// 핸들러를 `any PackageQuery`로 주입해 검증). 이 스모크 테스트는 그 재사용이 컴파일됨을 보장한다.
final class PackageQueryReuseTests: XCTestCase {
    func testInMemoryQueryReusableFromAPITestTarget() async throws {
        let query: any PackageQuery = ReadFixtures.query
        let result = try await query.listReleases(scope: "demo", name: "example", authorization: .unrestricted)
        XCTAssertEqual(result.latestVersion?.precedenceDescription, "2.0.0-rc.1")
        XCTAssertEqual(result.releases.count, 4)

        let manifests = try await query.manifests(scope: "demo", name: "example", version: "1.0.0", authorization: .unrestricted)
        XCTAssertEqual(manifests.alternates.map(\.swiftToolsVersion), ["4.0", "5.9", "5.10"])
        XCTAssertEqual(manifests.alternates.first?.filename, "Package@swift-4.swift")
    }
}
