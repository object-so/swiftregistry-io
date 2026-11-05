import RegistryCore

/// **이 서버의 라우트 트리와 겹쳐 도달 불가가 되는 스코프.**
///
/// 🔴 **Vapor 라우터는 백트래킹하지 않는다.** 루트에서 정적 세그먼트가 파라미터(`:scope`)를
/// 이기고, 그 아래에 `:name` 이 없으면 곧바로 404다. 그래서 `api` 스코프를 클레임하면
/// `GET /api/mypkg/1.0.0` 이 **검증도 경고도 에러 메시지도 없이** 라우터 404가 된다(#322).
/// 구문은 멀쩡하므로 문법 검증으로는 걸리지 않는다 — 막아야 하는 것은 **도달 가능성**이다.
///
/// 🔴 **이 규칙은 `Scope`(RegistryCore)에 넣지 않는다.** `Scope` 는 SE-0292 **프로토콜 구문**을
/// 모델링하며, `RegistriesConfiguration`·`MirrorMapFile` 등이 **다른 레지스트리의 설정**을 파싱할
/// 때도 쓴다. 우리 라우트 사정 때문에 남의 유효한 스코프(`api` 등)가 거부되면 기존
/// `registries.json` 항목이 조회 불가가 되고 무관한 미러 설정이 깨진다. 제약의 출처가
/// "프로토콜"이 아니라 "이 서버의 라우터"이므로, 강제 지점도 **이 서버가 스코프를 클레임할 때**다.
enum ReservedScope {
    /// 루트 레벨 정적 경로 세그먼트(정규형).
    ///
    /// 🔴 **이 목록은 실제 라우트 트리와 테스트로 결속돼 있다.**
    /// `ReservedScopeRouteTests` 가 부팅한 앱에서 루트 정적 세그먼트를 뽑아 양방향으로 대조하므로,
    /// 새 루트 라우트를 여기 등록하지 않고 추가하면 CI 가 막는다. 주석으로 "동기화할 것"이라고
    /// 쓰는 대신 **기계가 확인하게** 한 것이다 — 사람이 지키는 동기화는 지켜지지 않는다.
    static let names: Set<String> = [
        "api",
        "availability",
        "healthz",
        "identifiers",
        "login",
        "readyz",
        "publish-jobs",
        "search",
    ]

    /// RFC 9457 `type` URI. **클라이언트가 문자열 매칭 없이 이 사유를 구별**할 수 있게 한다 —
    /// 대시보드가 상태 코드만 보고 "일시적 서버 오류"로 뭉개면, 사용자는 절대 통과할 수 없는
    /// 입력을 계속 재시도하게 된다(#322 리뷰 지적).
    static let problemType = "https://swiftregistry.io/problems/reserved-scope"

    /// 클레임하려는 스코프가 라우트와 충돌하는지 판정한다.
    ///
    /// 판정은 **정규형**(`Scope.value`)으로 한다. 스코프는 대소문자를 무시하므로 `API` 도 같은
    /// 라우트와 충돌하며, 원본 표기로 비교하면 대문자 표기가 검사를 우회한다.
    static func isReserved(_ scope: Scope) -> Bool {
        names.contains(scope.value)
    }
}
