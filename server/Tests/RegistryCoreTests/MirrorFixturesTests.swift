import Foundation
import Testing
import RegistryTestSupport
@testable import RegistryCore

/// (#73) 공유 미러 fixture가 결정론적 위반/pass 리포트를 산출하는지 검증한다. core·api·cli·web이 같은 fixture를 쓴다.
@Suite("Mirror 공용 fixture(#73)")
struct MirrorFixturesTests {

    @Test("미러 없음 → GitHub 3개 registry_miss(위반), 내부 호스트 not_public")
    func violationReport() {
        let d = MirrorFixtures.violationDiagnoses
        #expect(d.count == 4)
        #expect(d.map(\.status) == [.registryMiss, .registryMiss, .registryMiss, .notPublic])
        let violations = MirrorDiagnostics.violations(d)
        #expect(violations.count == 3)
        #expect(violations.allSatisfy { $0.repositoryURL.host == "github.com" }, "위반은 GitHub 의존성뿐")
    }

    @Test("미러 적용 → GitHub 3개 resolved(scope·name 치환), 내부 호스트 not_public, 위반 0")
    func passReport() {
        let d = MirrorFixtures.passDiagnoses
        #expect(d.map(\.status) == [.resolved, .resolved, .resolved, .notPublic])
        #expect(MirrorDiagnostics.violations(d).isEmpty, "미러 적용 시 위반 없음(pass)")
        #expect(d[0].resolvedScope?.value == "apple")
        #expect(d[0].resolvedName?.value == "swift-nio")
        #expect(d[2].resolvedScope?.value == "vapor")
        #expect(d[3].resolvedScope == nil, "not_public은 치환 식별자 없음")
    }

    @Test("골든 진단은 결정론적")
    func deterministic() {
        #expect(MirrorFixtures.violationDiagnoses == MirrorFixtures.violationDiagnoses)
        #expect(MirrorFixtures.passDiagnoses == MirrorFixtures.passDiagnoses)
    }

    @Test("Package.resolved fixture는 유효 JSON이고 4개 pin(v2)을 담는다")
    func packageResolvedIsValid() throws {
        let data = Data(MirrorFixtures.packageResolvedJSON.utf8)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect((obj?["pins"] as? [[String: Any]])?.count == 4)
        #expect(obj?["version"] as? Int == 2)
    }
}
