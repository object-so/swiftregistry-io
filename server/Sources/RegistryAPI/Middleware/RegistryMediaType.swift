import Foundation
import Vapor

/// SE-0292 레지스트리 미디어 타입 `application/vnd.swift.registry[.v{N}][+{suffix}]`.
/// 협상은 **API 버전**을 강제하고(미지원→415, 형식오류→400), suffix(+json/+swift/+zip)는
/// 보존만 한다(엔드포인트가 `accepts(_:)`로 강제). `q=0`은 해당 표현 비수용으로 처리한다.
struct RegistryMediaType: Equatable, Sendable {
    var apiVersion: Int
    var suffix: SuffixRequest

    /// 정의된 표현 suffix(SE-0292 그래머).
    enum Suffix: String, Sendable, Equatable {
        case json
        case swift
        case zip
    }

    /// 요청이 명시한 suffix. bare(`+` 없음)·정의된 suffix·정의되지 않은 suffix(예: xml)를 구분한다.
    enum SuffixRequest: Equatable, Sendable {
        case unspecified
        case known(Suffix)
        case unknown(String)
    }

    static let supportedVersion = 1
    private static let prefix = "application/vnd.swift.registry"

    enum Negotiation: Equatable {
        /// 레지스트리 vnd 타입이 없음(또는 `*/*`) → 기본 v1로 서빙.
        case absent
        /// v1 레지스트리 타입 수용.
        case acceptable(RegistryMediaType)
        /// 레지스트리 타입이지만 미지원 API 버전(415).
        case unsupportedVersion(Int)
        /// 레지스트리 타입이지만 버전 형식이 잘못됨(예: `vx`) → 400.
        case malformed
        /// 레지스트리 타입을 모두 `q=0`으로 배제 → 406.
        case notAcceptable
    }

    /// 핸들러용: 이 요청이 해당 표현을 받아들이는가(미지정이면 허용).
    func accepts(_ expected: Suffix) -> Bool {
        switch suffix {
        case .unspecified: return true
        case .known(let value): return value == expected
        case .unknown: return false
        }
    }

    /// Accept 헤더 값들(`req.headers[.accept]`)을 협상한다.
    static func negotiate(accept values: [String]) -> Negotiation {
        var firstProblem: Negotiation?
        var sawExcluded = false

        for raw in values {
            for piece in raw.split(separator: ",") {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                let segments = trimmed.split(separator: ";", omittingEmptySubsequences: false)
                let mediaType = segments[0].trimmingCharacters(in: .whitespaces).lowercased()
                guard mediaType == prefix || mediaType.hasPrefix(prefix) else { continue }

                let afterPrefix = mediaType.dropFirst(prefix.count)
                var version: Int?
                var versionMalformed = false
                var suffixString: String?

                if afterPrefix.isEmpty {
                    version = supportedVersion                    // bare → v1 암묵
                } else if afterPrefix.hasPrefix("+") {
                    version = supportedVersion                    // 버전 없는 suffix → v1 암묵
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
                    if let parsed = Int(versionPart) { version = parsed } else { versionMalformed = true }
                } else {
                    continue                                      // 예: ...registryfoo — 우리 타입 아님
                }

                if quality(of: segments.dropFirst()) <= 0 { sawExcluded = true; continue }
                if versionMalformed { firstProblem = firstProblem ?? .malformed; continue }
                guard let resolved = version else { continue }
                if resolved != supportedVersion {
                    firstProblem = firstProblem ?? .unsupportedVersion(resolved)
                    continue
                }
                let suffix: SuffixRequest = suffixString.map { string in
                    Suffix(rawValue: string).map(SuffixRequest.known) ?? .unknown(string)
                } ?? .unspecified
                return .acceptable(.init(apiVersion: resolved, suffix: suffix))
            }
        }

        if let problem = firstProblem { return problem }
        if sawExcluded { return .notAcceptable }
        return .absent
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

/// 협상된 미디어 타입을 다운스트림 핸들러에 전달하는 storage 키.
struct RegistryMediaTypeKey: StorageKey {
    typealias Value = RegistryMediaType
}

extension Request {
    /// 협상된 레지스트리 미디어 타입(미들웨어가 설정). 없으면 기본 v1/미지정.
    var registryMediaType: RegistryMediaType {
        storage[RegistryMediaTypeKey.self] ?? RegistryMediaType(apiVersion: 1, suffix: .unspecified)
    }
}
