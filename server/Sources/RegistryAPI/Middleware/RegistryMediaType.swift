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
/// `accepts(_:)`로 확인한다(여러 suffix를 제시한 클라이언트도 올바르게 처리).
struct RegistryAccept: Equatable, Sendable {
    /// 전체 와일드카드(`*/*`, q>0)·Accept 부재 → 모든 표현 허용.
    var acceptsAnySuffix: Bool
    /// 명시적으로 제시한 정의된 suffix들.
    var suffixes: Set<RegistrySuffix>
    /// 명시적으로 `q=0`으로 배제된 suffix들. 더 일반적인 와일드카드보다 우선한다(RFC 7231 §5.3.2).
    var excluded: Set<RegistrySuffix> = []

    func accepts(_ suffix: RegistrySuffix) -> Bool {
        guard !excluded.contains(suffix) else { return false }
        return acceptsAnySuffix || suffixes.contains(suffix)
    }

    static let any = RegistryAccept(acceptsAnySuffix: true, suffixes: [])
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

    static func negotiate(accept values: [String]) -> RegistryNegotiation {
        var acceptsAny = false
        var suffixes = Set<RegistrySuffix>()
        var excluded = Set<RegistrySuffix>()
        var hasAcceptable = false
        var firstProblem: RegistryNegotiation?
        var sawAnyToken = false

        for raw in values {
            for piece in raw.split(separator: ",") {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                sawAnyToken = true
                let segments = trimmed.split(separator: ";", omittingEmptySubsequences: false)
                let mediaType = segments[0].trimmingCharacters(in: .whitespaces).lowercased()
                let q = quality(of: segments.dropFirst())

                // 타입 와일드카드: `*/*` → 모든 표현, `application/*`/`text/*` → 해당 최상위 타입의
                // 응답을 갖는 표현만 커버(예: `application/*` = JSON·ZIP, swift 매니페스트는 text라 제외).
                if mediaType.hasSuffix("/*") {
                    let topType = mediaType.dropLast(2)
                    if topType == "*" {
                        if q > 0 { acceptsAny = true; hasAcceptable = true }
                    } else if q > 0 {
                        let covered = RegistrySuffix.allCases.filter { $0.responseTopLevelType == topType }
                        if !covered.isEmpty { suffixes.formUnion(covered); hasAcceptable = true }
                    }
                    continue                                  // q=0은 sawAnyToken만(→ 호환 없으면 406)
                }
                // 구체적 응답 타입(`application/json`·`application/zip`·`text/x-swift`) 직접 수용/배제.
                if let concrete = RegistrySuffix.matching(responseMediaType: mediaType) {
                    if q > 0 { suffixes.insert(concrete); hasAcceptable = true } else { excluded.insert(concrete) }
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

                // 우리 지원 버전의 특정 표현을 q=0으로 배제하면 후보에서 제거(와일드카드보다 우선).
                if q <= 0 {
                    if version == RegistryAPIVersion.supported {
                        if let string = suffixString {
                            if let known = RegistrySuffix(rawValue: string) { excluded.insert(known) }
                        } else {
                            excluded.insert(.json)           // bare/버전만 → JSON 기본 배제
                        }
                    }
                    continue
                }
                if versionMalformed { firstProblem = firstProblem ?? .malformed; continue }
                guard let resolved = version else { continue }
                if resolved != RegistryAPIVersion.supported {
                    firstProblem = firstProblem ?? .unsupportedVersion(resolved)
                    continue
                }
                hasAcceptable = true
                if let string = suffixString {
                    if let known = RegistrySuffix(rawValue: string) { suffixes.insert(known) }
                    // 알 수 없는 suffix는 어떤 표현도 허용하지 않는다(핸들러가 415).
                } else {
                    suffixes.insert(.json)                   // bare/버전만 → JSON 기본(SE-0292 ABNF)
                }
            }
        }

        if hasAcceptable {
            return .acceptable(RegistryAccept(acceptsAnySuffix: acceptsAny, suffixes: suffixes, excluded: excluded))
        }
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
