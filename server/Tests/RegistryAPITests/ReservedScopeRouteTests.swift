import Testing
import Vapor
@testable import RegistryAPI
@testable import RegistryCore

/// `Scope.reservedNames` 를 **실제 라우트 트리에 결속**시킨다.
///
/// #322 의 결함은 "목록이 틀렸다"가 아니라 **목록이 없었다**는 것이고, 목록을 만들어도
/// 라우트가 늘면 낡는다는 것이 다음 문제다. 주석에 "동기화할 것"이라고 쓰는 방식은
/// 이 저장소에서 이미 여러 번 실패했으므로, 여기서는 **부팅한 앱에서 루트 정적 세그먼트를
/// 직접 뽑아** 예약 목록에 들어 있는지 기계가 확인한다.
///
/// 새 루트 라우트를 `Scope.reservedNames` 등록 없이 추가하면 이 테스트가 깨진다.
@Suite("예약 스코프 ↔ 루트 라우트 결속")
struct ReservedScopeRouteTests {
    /// 부팅된 앱의 **루트 레벨 정적 세그먼트**(소문자)를 모은다.
    ///
    /// 파라미터(`:scope`)·와일드카드로 시작하는 라우트는 스코프와 충돌하지 않으므로 제외한다 —
    /// 충돌은 정적 세그먼트가 파라미터를 이길 때만 일어난다.
    private func rootStaticSegments(of app: Application) -> Set<String> {
        Set(
            app.routes.all.compactMap { route -> String? in
                guard case .constant(let segment) = route.path.first else { return nil }
                return segment.lowercased()
            }
        )
    }

    @Test("루트 정적 세그먼트는 모두 예약 스코프여야 한다")
    func rootStaticSegmentsAreAllReserved() async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            try routes(app)

            let roots = rootStaticSegments(of: app)
            // 0건이면 "충돌 없음"이 아니라 **라우트 등록이 안 된 것**이다. 그 상태로 통과하면
            // 이 테스트는 아무것도 지키지 않는다 — 빈 결과를 성공으로 읽지 않도록 먼저 센다.
            #expect(!roots.isEmpty, "라우트가 하나도 등록되지 않았다 — 이 테스트가 무력화된 상태다")

            let unregistered = roots.subtracting(Scope.reservedNames)
            #expect(
                unregistered.isEmpty,
                """
                루트 라우트 \(unregistered.sorted()) 가 Scope.reservedNames 에 없다.
                이 이름의 스코프는 클레임되어도 라우터 404 가 되어 조용히 사용 불가가 된다(#322).
                Scope.reservedNames 에 추가할 것.
                """
            )
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("예약 목록에 실제로 존재하지 않는 이름이 섞여 있지 않다")
    func reservedNamesHaveNoStaleEntries() async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            try routes(app)

            let roots = rootStaticSegments(of: app)
            let stale = Scope.reservedNames.subtracting(roots)
            // 반대 방향도 본다. 라우트가 사라졌는데 예약어만 남으면 **쓸 수 있는 이름을 계속
            // 막는다** — 과잉 차단은 조용해서 더 오래 남는다.
            #expect(
                stale.isEmpty,
                "예약어 \(stale.sorted()) 에 대응하는 루트 라우트가 없다 — 라우트가 제거됐다면 예약도 풀 것"
            )
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
