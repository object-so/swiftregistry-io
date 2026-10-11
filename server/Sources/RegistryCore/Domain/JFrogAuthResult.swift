/// HTTP 응답 분류. nil은 연결 실패이며 정책 거부는 요청 전에 blocked로 판정한다.
/// API의 연결 점검과 CLI `jfrog test-auth`가 같은 규칙을 쓴다.
public struct JFrogAuthResult: Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case ok, unauthorized, forbidden, unreachable, blocked, unexpected }
    public let status: Status
    /// 토큰이 **거부됐는지**만 확정한다: 401이면 false, 그 밖에는 nil.
    public let authenticated: Bool?

    public init(status: Status, authenticated: Bool?) {
        self.status = status
        self.authenticated = authenticated
    }

    public static func classify(statusCode: Int?, hasToken: Bool) -> Self {
        guard let statusCode else { return Self(status: .unreachable, authenticated: nil) }
        switch statusCode {
        // 🔴 2xx 로는 «토큰이 통했다»고 말하지 않는다. 익명 접근을 허용하는 엔드포인트, Authorization 을 무시하는
        // 엔드포인트, 아무 Bearer 값에나 2xx 를 주는 게이트웨이를 이 요청만으로는 구별할 수 없다. 신원이 있어야만
        // 성공하는 JFrog 호출로 확인하려면 저장소의 경로 구조를 가정해야 하는데, 아는 것은 검증된 base URL 하나뿐이다.
        case 200..<300: return Self(status: .ok, authenticated: nil)
        // 401 은 «자격증명이 없거나 틀렸다»는 뜻이다.
        case 401: return Self(status: .unauthorized, authenticated: hasToken ? false : nil)
        // 403 은 다르다 — 올바른 토큰이 이 경로나 메서드에 대한 권한만 없어도 온다. 인증 실패로 보고하지 않는다.
        case 403: return Self(status: .forbidden, authenticated: nil)
        default: return Self(status: .unexpected, authenticated: nil)
        }
    }
}
