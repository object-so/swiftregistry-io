/// 패키지 스코프(예: `mona`). SwiftPM 레지스트리 규약(SE-0292)을 따른다:
/// ASCII 알파뉴메릭으로 시작, 하이픈은 선두·말미·연속 불가, 1–39자, **대소문자 무시**.
///
/// 저장·비교에는 소문자 정규형(`value`)을 사용한다. 같은 스코프의 대소문자만 다른 표기는
/// 동일한 정규형으로 수렴하므로 유니크 제약/충돌 판정이 일관된다.
public struct Scope: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    /// 소문자 정규형 값.
    public let value: String

    /// 루트 라우트와 겹쳐 **도달 불가**가 되는 예약 스코프(정규형).
    ///
    /// 🔴 **Vapor 라우터는 백트래킹하지 않는다.** 루트에서 정적 세그먼트가 파라미터(`:scope`)를
    /// 이기고, 그 아래에 `:name` 파라미터가 없으면 곧바로 404다. 즉 `api` 스코프를 클레임하면
    /// `GET /api/mypkg/1.0.0` 이 **검증도 경고도 에러 메시지도 없이** 라우터 404가 된다.
    /// 구문은 멀쩡하므로 문법 검증으로는 걸리지 않는다 — **도달 가능성**을 여기서 막는다.
    ///
    /// 🔴 **이 목록은 실제 라우트 트리와 테스트로 결속돼 있다.**
    /// `RegistryAPITests/ReservedScopeRouteTests` 가 부팅한 앱에서 루트 정적 세그먼트를 뽑아
    /// 이 집합에 포함되는지 검사하므로, 새 루트 라우트를 여기 등록하지 않고 추가하면 CI 가 막는다.
    /// 주석으로 "동기화할 것"이라고 쓰는 대신 **기계가 확인하게** 한 것이다 — 사람이 지키는
    /// 동기화는 지켜지지 않고, 그 결과가 바로 이 결함이었다.
    public static let reservedNames: Set<String> = [
        "api",
        "healthz",
        "identifiers",
        "login",
        "readyz",
    ]

    /// 임의 표기를 검증·정규화해 스코프를 만든다.
    /// - Throws: 구문 위반 시 ``ScopeError/invalid(_:)``, 루트 라우트와 겹치면 ``ScopeError/reserved(_:)``.
    public init(_ raw: String) throws {
        // ASCII 검증을 **소문자화 이전**에 수행한다. 유니코드 케이스 폴딩은 비-ASCII 문자를
        // ASCII로 매핑할 수 있어(예: Kelvin 기호 `K`(U+212A) → `k`), 소문자화 후 검증하면
        // 비-ASCII 입력이 통과해 정규형이 충돌할 수 있다.
        guard IdentifierRules.isValid(raw, separators: ["-"], maxLength: 39) else {
            throw ScopeError.invalid(raw)
        }
        let normalized = raw.lowercased()
        // 예약어 판정은 **정규형**으로 한다. 스코프는 대소문자를 무시하므로 `API` 도 같은
        // 라우트와 충돌한다 — 원본 표기로 비교하면 대문자 표기가 검사를 우회한다.
        guard !Self.reservedNames.contains(normalized) else {
            throw ScopeError.reserved(normalized)
        }
        self.value = normalized
    }

    public var description: String { value }

    public static func < (lhs: Scope, rhs: Scope) -> Bool { lhs.value < rhs.value }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// ``Scope`` 검증 실패 사유.
public enum ScopeError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 스코프 구문 규칙(알파뉴메릭 시작, 하이픈 제약, 1–39자)을 위반했다.
    case invalid(String)

    /// 구문은 유효하지만 루트 라우트와 겹쳐 **도달 불가**한 이름이다(``Scope/reservedNames``).
    case reserved(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 스코프 '\(raw)': 알파뉴메릭으로 시작하고 하이픈은 선두·말미·연속이 아닌 1–39자여야 합니다."
        case .reserved(let raw):
            // 왜 막는지까지 알려준다 — 구문은 멀쩡하므로 사용자는 이유를 짐작할 수 없다.
            return "예약된 스코프 '\(raw)': 레지스트리 루트 경로와 겹쳐 패키지 요청이 라우팅되지 않습니다. 다른 이름을 쓰세요."
        }
    }
}
