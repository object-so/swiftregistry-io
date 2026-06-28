import Foundation

/// SwiftPM `mirrors.json`(의존성 미러 매핑)의 **비파괴** 도메인 모델(#56). 원격 URL(`original`)을 레지스트리/
/// 내부 미러(`mirror`)로 매핑한다. 최상위 객체와 각 항목의 미지 키를 ``JSONValue`` 로 보존하고, `object` 배열의
/// 매핑만 타입 안전하게 다룬다(upsert는 `original` 기준 — 중복 원격을 만들지 않는다).
public struct MirrorsConfiguration: Equatable, Sendable {
    /// 최상위 JSON 객체(미지 키 포함 — 비파괴 보존).
    public private(set) var root: [String: JSONValue]

    public static let currentVersion = 1

    public init() {
        root = ["object": .array([]), "version": .int(Self.currentVersion)]
    }

    public init(root: [String: JSONValue]) { self.root = root }

    public static func parse(_ data: Data) throws -> MirrorsConfiguration {
        let value = try JSONValue.parse(data)
        guard let object = value.objectValue else { throw ConfigurationError.notAnObject }
        return MirrorsConfiguration(root: object)
    }

    /// 결정적(정렬 키·2-스페이스) 직렬화. 수치는 원시 lexeme verbatim 보존(임의 정밀도 손실 없음).
    public func serialized() throws -> Data {
        JSONValue.object(root).serialized()
    }

    public var version: Int { root["version"]?.intValue ?? Self.currentVersion }

    /// 원격→미러 매핑 한 건.
    public struct Mapping: Equatable, Sendable {
        public let original: String
        public let mirror: String
        public init(original: String, mirror: String) { self.original = original; self.mirror = mirror }
    }

    /// 현재 매핑 목록(original/mirror가 모두 문자열인 항목만; 미지 키는 보존되지만 여기엔 노출되지 않음).
    public var mappings: [Mapping] {
        (root["object"]?.arrayValue ?? []).compactMap { item in
            guard let original = item["original"]?.stringValue, let mirror = item["mirror"]?.stringValue else { return nil }
            return Mapping(original: original, mirror: mirror)
        }
    }

    /// `original`→`mirror` 매핑을 추가/갱신한다(같은 `original`이면 그 항목의 미지 키를 보존하고 `mirror`만 갱신).
    /// 두 엔드포인트 모두 형식 검증(비어 있지 않고 URL/scp 형태). 다른 매핑·미지 최상위 키는 보존한다.
    public mutating func setMirror(original: String, mirror: String) throws {
        let validatedOriginal = try Self.validateEndpoint(original)
        let validatedMirror = try Self.validateEndpoint(mirror)
        var list = root["object"]?.arrayValue ?? []
        // 같은 `original`의 **모든** 항목을 찾는다 — 이전 도구·수동 편집이 남긴 중복을 하나로 collapse한다
        // (비파괴 의도와 충돌하던 stale 중복 제거 — #56 Codex R3). 첫 매치의 미지 키는 보존하고 `mirror`만 갱신.
        let matches = list.indices.filter { list[$0]["original"]?.stringValue == validatedOriginal }
        if let first = matches.first {
            var entry = list[first].objectValue ?? [:]
            entry["mirror"] = .string(validatedMirror)
            list[first] = .object(entry)
            for index in matches.dropFirst().reversed() { list.remove(at: index) }   // 뒤에서부터 지워 인덱스 안정
        } else {
            list.append(.object(["original": .string(validatedOriginal), "mirror": .string(validatedMirror)]))
        }
        root["object"] = .array(list)
        if root["version"] == nil { root["version"] = .int(Self.currentVersion) }
    }

    /// `original` 매핑을 제거한다(다른 매핑·미지 키 보존). 없으면 no-op.
    public mutating func removeMirror(original: String) {
        guard var list = root["object"]?.arrayValue else { return }
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        list.removeAll { $0["original"]?.stringValue == trimmed }
        root["object"] = .array(list)
    }

    /// mirror 엔드포인트 검증. SwiftPM `set-mirror`는 **URL 또는 식별자(identity)** 를 모두 받으므로 셋 다 허용한다:
    /// (1) URL(`scheme://…`), (2) scp 형태(`user@host:path`), (3) 패키지 식별자(`swift-log`·`apple.swift-nio`).
    /// **자격증명 누출 차단**(#56 P1): 토큰이 커밋 대상 파일로 새지 않도록 **userinfo**(`user[:pass]@`)·**query**(`?…`)·
    /// **fragment**(`#…`)·공백을 가진 엔드포인트는 거부한다(정밀 정규화는 setup 명령(#59/#60)의 책임).
    static func validateEndpoint(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ConfigurationError.invalidMirror(raw) }
        // 로컬 파일시스템 경로 미러(SwiftPM `set-mirror --mirror /tmp/mirror`는 bare 경로를 그대로 mirrors.json에
        // 쓴다): 절대/상대/홈 경로를 허용한다. 경로엔 자격증명 벡터(userinfo)가 없으므로 **공백 포함 경로도 허용**하되,
        // 제어문자(C0 <0x20·DEL 0x7F·유니코드 줄바꿈 NEL/LS/PS)는 거부한다(파일명 부적합·로그 injection 안전).
        // query/fragment는 경로 문자로서 허용. 공백은 허용(파일명에 합법).
        if Self.isLocalPath(trimmed) {
            guard !trimmed.contains(where: { $0.isNewline }),
                  !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
                throw ConfigurationError.invalidMirror(raw)
            }
            return trimmed
        }
        guard !trimmed.contains(where: \.isWhitespace),
              !trimmed.contains("?"), !trimmed.contains("#") else {
            throw ConfigurationError.invalidMirror(raw)   // 공백·query·fragment(토큰 벡터) 거부
        }
        if trimmed.contains("://") {
            guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
                throw ConfigurationError.invalidMirror(raw)
            }
            // **비밀번호(userinfo password)는 어떤 scheme에서도 금지**(자격증명 누출). 그 외는 scheme별로 분기:
            guard url.password == nil else { throw ConfigurationError.invalidMirror(raw) }
            switch scheme {
            case "file":
                // 로컬 체크아웃 미러: host 없음 허용, userinfo는 없어야 한다.
                guard url.user == nil else { throw ConfigurationError.invalidMirror(raw) }
            case "ssh":
                // `git@host`의 사용자명은 SSH 관례(비밀 아님) — 허용하되 **평문 사용자명만**. `url.password`는 위에서
                // 막지만 `ssh://git%3Asecret@host`처럼 percent-encoding으로 `:`(비밀번호)·기타 문자를 밀반입할 수
                // 있으므로, **인코딩 전 원시 userinfo**(`percentEncodedUser`)가 평문 SSH 사용자명 문자집합인지 검사한다.
                guard let host = url.host, !host.isEmpty else { throw ConfigurationError.invalidMirror(raw) }
                if let rawUser = URLComponents(string: trimmed)?.percentEncodedUser {
                    guard rawUser.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else {
                        throw ConfigurationError.invalidMirror(raw)   // `%`·`:` 등 인코딩 밀반입 차단
                    }
                }
            case "git":
                // git:// 은 **익명 프로토콜**(인증 없음) — userinfo 자체를 금지(자격증명을 담을 자리가 없어야 한다). host 필수.
                guard url.user == nil, let host = url.host, !host.isEmpty else { throw ConfigurationError.invalidMirror(raw) }
            default:
                // http(s) 등: userinfo는 대개 토큰 → 금지. host 필수.
                guard url.user == nil, let host = url.host, !host.isEmpty else { throw ConfigurationError.invalidMirror(raw) }
            }
            return trimmed
        }
        if let at = trimmed.firstIndex(of: "@") {
            // scp 형식 `user@host:path`: `@` 앞(user)에 `:`가 있으면 `user:pass@`(비밀번호)로 보고 거부, `:`(host:path) 필요.
            guard !trimmed[trimmed.startIndex..<at].contains(":"),
                  trimmed[trimmed.index(after: at)...].contains(":") else {
                throw ConfigurationError.invalidMirror(raw)
            }
            return trimmed
        }
        // 패키지 식별자(scheme·`@` 없음): scope.name 류의 식별자 문자만 허용(`/` 등 경로 문자 불가 → URL 오인 방지).
        guard trimmed.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else {
            throw ConfigurationError.invalidMirror(raw)
        }
        return trimmed
    }

    /// SwiftPM가 mirrors.json에 그대로 쓰는 **로컬 파일시스템 경로** 미러인지 판별(절대 `/`·상대 `./`·`../`·홈 `~/`,
    /// 또는 `.`/`..`). scheme URL·scp형·식별자와 구분해 bare 경로를 허용하기 위함.
    /// **`//`(scheme-relative/네트워크 경로)는 제외** — `//user:pw@host`가 로컬 경로로 오인돼 userinfo 가드를
    /// 우회하면 자격증명이 커밋 대상 파일에 평문 저장된다. `//`는 URL/scp 분기로 내려보내 거부되게 한다.
    private static func isLocalPath(_ s: String) -> Bool {
        guard !s.hasPrefix("//") else { return false }
        return s.hasPrefix("/") || s.hasPrefix("./") || s.hasPrefix("../") || s.hasPrefix("~/") || s == "." || s == ".."
    }
}
