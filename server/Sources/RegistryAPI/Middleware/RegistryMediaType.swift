import Foundation
import Vapor

enum RegistryAPIVersion {
    static let supported = 1
}

/// SE-0292 레지스트리 표현 suffix.
enum RegistrySuffix: String, Sendable, Equatable, CaseIterable {
    case json
    case swift
    case zip

    /// 이 표현의 실제 응답 Content-Type(클라이언트가 구체 타입으로도 협상할 수 있다).
    var responseMediaType: String {
        switch self {
        case .json: return "application/json"
        case .swift: return "text/x-swift"
        case .zip: return "application/zip"
        }
    }

    /// 응답 Content-Type의 최상위 타입(`application`·`text`) — 타입 와일드카드 매칭용.
    var responseTopLevelType: Substring {
        responseMediaType.prefix { $0 != "/" }
    }

    /// 구체적 응답 미디어 타입으로 suffix를 찾는다(`application/zip` → `.zip`).
    static func matching(responseMediaType: String) -> RegistrySuffix? {
        allCases.first { $0.responseMediaType == responseMediaType }
    }
}

/// 협상 결과: 클라이언트가 v1에서 **수용 가능한 표현 집합**. 엔드포인트별 핸들러가 자신의 표현을
/// `accepts(_:)`로 확인한다. RFC 7231 §5.3.2 구체성 우선순위가 협상 시 이미 해소되어 있다.
struct RegistryAccept: Equatable, Sendable {
    /// 수용 가능한 표현 집합(각 표현은 가장 구체적인 매칭 미디어 레인지의 q>0으로 확정).
    var suffixes: Set<RegistrySuffix>

    func accepts(_ suffix: RegistrySuffix) -> Bool { suffixes.contains(suffix) }

    /// Accept 부재 → 모든 표현 허용(기본 v1).
    static let any = RegistryAccept(suffixes: Set(RegistrySuffix.allCases))
}

/// `application/vnd.swift.registry[.v{N}][+{suffix}]` Accept 협상.
enum RegistryNegotiation: Equatable {
    /// 레지스트리 vnd 타입 없음(또는 일반 `*/*`) → 기본 v1, 모든 표현 허용.
    case absent
    /// v1 수용(제시한 표현 후보 집합).
    case acceptable(RegistryAccept)
    /// 미지원 API 버전 → 415.
    case unsupportedVersion(Int)
    /// 버전 형식 오류(예: `vx`) → 400.
    case malformed
    /// 호환 표현을 모두 `q=0`으로 배제 → 406.
    case notAcceptable

    private static let prefix = "application/vnd.swift.registry"

    // 미디어 레인지 구체성(RFC 7231 §5.3.2): 구체 타입/vnd > 타입 와일드카드 > 전체 와일드카드.
    private static let levelExact = 3
    private static let levelTypeWildcard = 2
    private static let levelFullWildcard = 1

    static func negotiate(accept values: [String]) -> RegistryNegotiation {
        // 각 표현(suffix)별 가장 구체적인 매칭 토큰의 (구체성 레벨, q)을 추적한다.
        var best: [RegistrySuffix: (level: Int, q: Double)] = [:]
        var firstProblem: RegistryNegotiation?
        var sawAnyToken = false

        func consider(_ suffix: RegistrySuffix, level: Int, q: Double) {
            if let cur = best[suffix], !(level > cur.level || (level == cur.level && q > cur.q)) { return }
            best[suffix] = (level, q)
        }

        for raw in values {
            for piece in raw.split(separator: ",") {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                sawAnyToken = true
                let segments = trimmed.split(separator: ";", omittingEmptySubsequences: false)
                let mediaType = segments[0].trimmingCharacters(in: .whitespaces).lowercased()
                let q = quality(of: segments.dropFirst())

                // 타입 와일드카드: `*/*` → 모든 표현(레벨1), `application/*`/`text/*` → 해당 최상위
                // 타입의 응답을 갖는 표현만(레벨2; 예: `application/*` = JSON·ZIP, swift는 text라 제외).
                // q=0이라도 구체성 우선순위에 반영해야 와일드카드 배제가 올바르게 동작한다.
                if mediaType.hasSuffix("/*") {
                    let topType = mediaType.dropLast(2)
                    if topType == "*" {
                        for suffix in RegistrySuffix.allCases { consider(suffix, level: levelFullWildcard, q: q) }
                    } else {
                        for suffix in RegistrySuffix.allCases where suffix.responseTopLevelType == topType {
                            consider(suffix, level: levelTypeWildcard, q: q)
                        }
                    }
                    continue
                }
                // 구체적 응답 타입(`application/json`·`application/zip`·`text/x-swift`) — 구체성 최상위.
                if let concrete = RegistrySuffix.matching(responseMediaType: mediaType) {
                    consider(concrete, level: levelExact, q: q)
                    continue
                }
                guard mediaType == prefix || mediaType.hasPrefix(prefix) else { continue }

                let afterPrefix = mediaType.dropFirst(prefix.count)
                var version: Int?
                var versionMalformed = false
                var suffixString: String?
                if afterPrefix.isEmpty {
                    version = RegistryAPIVersion.supported
                } else if afterPrefix.hasPrefix("+") {
                    version = RegistryAPIVersion.supported
                    suffixString = String(afterPrefix.dropFirst())
                } else if afterPrefix.hasPrefix(".v") {
                    let rest = afterPrefix.dropFirst(2)
                    let versionPart: Substring
                    if let plus = rest.firstIndex(of: "+") {
                        versionPart = rest[..<plus]
                        suffixString = String(rest[rest.index(after: plus)...])
                    } else {
                        versionPart = rest
                    }
                    if let parsed = parseVersion(versionPart) { version = parsed } else { versionMalformed = true }
                } else {
                    continue
                }

                if versionMalformed {
                    if q > 0 { firstProblem = firstProblem ?? .malformed }
                    continue
                }
                guard let resolved = version else { continue }
                if resolved != RegistryAPIVersion.supported {
                    if q > 0 { firstProblem = firstProblem ?? .unsupportedVersion(resolved) }
                    continue
                }
                // v1 레지스트리 vnd 타입 — 구체 표현으로 취급(q=0이면 해당 표현 배제로 반영).
                if let string = suffixString {
                    if let known = RegistrySuffix(rawValue: string) { consider(known, level: levelExact, q: q) }
                    // 알 수 없는 suffix(`+xml` 등)는 어떤 표현도 아님 → 무시(전부 비호환이면 406).
                } else {
                    consider(.json, level: levelExact, q: q)   // bare/버전만 → JSON 기본(SE-0292 ABNF)
                }
            }
        }

        let acceptable = Set(best.filter { $0.value.q > 0 }.map(\.key))
        if !acceptable.isEmpty { return .acceptable(RegistryAccept(suffixes: acceptable)) }
        if let problem = firstProblem { return problem }
        // 명시적 Accept가 있으나 호환 표현이 전혀 없음(q=0 배제·`text/html` 등) → 406.
        // Accept 부재(토큰 없음)만 기본 v1으로 서빙한다.
        if sawAnyToken { return .notAcceptable }
        return .absent
    }

    /// 레지스트리 API 버전 토큰을 엄격히 파싱한다(ASCII 숫자만, 선행 0 금지).
    /// `v01`·`v-1`·`vx` 등은 nil → 호출부가 `.malformed`로 처리한다.
    private static func parseVersion(_ part: Substring) -> Int? {
        guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        if part.count > 1, part.first == "0" { return nil }   // 선행 0(`v01`) 불허
        return Int(part)
    }

    /// 미디어 타입 파라미터에서 `q` 값을 읽는다(없으면 1.0).
    private static func quality(of params: ArraySlice<Substring>) -> Double {
        for param in params {
            let kv = param.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "q" else { continue }
            return Double(kv[1].trimmingCharacters(in: .whitespaces)) ?? 1.0
        }
        return 1.0
    }
}

/// 협상된 수용 표현을 다운스트림 핸들러에 전달하는 storage 키.
struct RegistryAcceptKey: StorageKey {
    typealias Value = RegistryAccept
}

extension Request {
    /// 협상된 레지스트리 수용 표현(미들웨어가 설정). 없으면 모든 표현 허용(기본 v1).
    var registryAccept: RegistryAccept {
        storage[RegistryAcceptKey.self] ?? .any
    }
}
