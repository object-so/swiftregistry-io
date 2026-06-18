import Foundation
import Vapor

/// SE-0292 레지스트리 미디어 타입 `application/vnd.swift.registry.v{N}+{suffix}`.
/// 협상은 **API 버전**을 중심으로 한다(미지원 버전 → 415). suffix(+json/+swift/+zip)는 엔드포인트가
/// 각자 강제하므로 여기서는 파싱만 한다.
struct RegistryMediaType: Equatable, Sendable {
    var apiVersion: Int
    /// 인식된 표현 suffix. bare(`...registry`)거나 인식 불가 suffix면 nil.
    var suffix: Suffix?

    enum Suffix: String, Sendable, Equatable {
        case json
        case swift
        case zip
    }

    static let supportedVersion = 1
    private static let prefix = "application/vnd.swift.registry"

    /// Accept 헤더 협상 결과.
    enum Negotiation: Equatable {
        /// 레지스트리 vnd 타입이 없음(또는 `*/*`) → 기본 v1로 서빙.
        case absent
        /// v1 레지스트리 타입 수용.
        case acceptable(RegistryMediaType)
        /// 레지스트리 타입이지만 미지원 API 버전.
        case unsupportedVersion(Int)
    }

    /// Accept 헤더 값들(`req.headers[.accept]`)을 협상한다. 수용 가능한 v1이 있으면 그것을, 없고
    /// 미지원 버전만 있으면 그 버전을, 둘 다 없으면 `.absent`를 반환한다.
    static func negotiate(accept values: [String]) -> Negotiation {
        var firstUnsupported: Int?
        for raw in values {
            for part in raw.split(separator: ",") {
                var token = part.trimmingCharacters(in: .whitespaces).lowercased()
                if let semicolon = token.firstIndex(of: ";") {
                    token = String(token[..<semicolon]).trimmingCharacters(in: .whitespaces)
                }
                guard token == prefix || token.hasPrefix(prefix + ".v") else { continue }

                if token == prefix {
                    return .acceptable(.init(apiVersion: supportedVersion, suffix: nil))
                }
                let rest = token.dropFirst(prefix.count + 2)  // ".v" 제거
                let versionPart: Substring
                var suffix: Suffix?
                if let plus = rest.firstIndex(of: "+") {
                    versionPart = rest[..<plus]
                    suffix = Suffix(rawValue: String(rest[rest.index(after: plus)...]))
                } else {
                    versionPart = rest
                }
                guard let version = Int(versionPart) else { continue }  // 형식 오류 토큰은 무시
                if version == supportedVersion {
                    return .acceptable(.init(apiVersion: version, suffix: suffix))
                }
                if firstUnsupported == nil { firstUnsupported = version }
            }
        }
        if let version = firstUnsupported { return .unsupportedVersion(version) }
        return .absent
    }
}

/// 협상된 미디어 타입을 다운스트림 핸들러에 전달하는 storage 키.
struct RegistryMediaTypeKey: StorageKey {
    typealias Value = RegistryMediaType
}

extension Request {
    /// 협상된 레지스트리 미디어 타입(미들웨어가 설정). 없으면 기본 v1.
    var registryMediaType: RegistryMediaType {
        storage[RegistryMediaTypeKey.self] ?? RegistryMediaType(apiVersion: 1, suffix: nil)
    }
}
