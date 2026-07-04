import Foundation

/// `Package.resolved`의 **읽기 전용** 파서(#62). 해석된 의존성 그래프의 각 pin(식별자·소스 종류·위치)을 뽑아
/// ``ConflictAnalyzer``가 Git URL ↔ registry 식별자 충돌을 진단하는 입력으로 쓴다. JSON 파싱은 ``JSONValue``를
/// 재사용한다(임의 정밀도·미지 키 보존). 파일은 절대 변경하지 않는다.

/// pin의 소스 종류. SwiftPM `Package.resolved`의 `kind` 필드에 대응한다.
public enum PinKind: Equatable, Sendable {
    /// `remoteSourceControl` — 원격 Git clone URL(레지스트리 식별자 충돌 분석 대상).
    case remoteSourceControl
    /// `localSourceControl` — 로컬 경로 의존성(원격 Git이 아니므로 레지스트리 충돌 분석에서 제외).
    case localSourceControl
    /// `registry` — SwiftPM 레지스트리(scope.name 식별자).
    case registry
    /// 미지/기타 종류(원문 보존).
    case other(String)
}

/// 해석된 의존성 한 개(식별자·종류·위치).
public struct ResolvedPin: Equatable, Sendable {
    /// SwiftPM이 계산한 패키지 식별자(Git는 last-path-component, registry는 scope.name). 비교는 소문자로 한다.
    public let identity: String
    public let kind: PinKind
    /// 소스 위치(Git clone URL 또는 registry 식별자). 없을 수 있다.
    public let location: String?

    public init(identity: String, kind: PinKind, location: String?) {
        self.identity = identity
        self.kind = kind
        self.location = location
    }
}

/// `Package.resolved`(v1 object 형식 / v2·v3 pins 배열)에서 pin 목록을 파싱하는 읽기 전용 유틸.
public enum PackageResolved {
    /// `Package.resolved` 바이트를 파싱한다(최상위 객체 아님 → throw). v2/v3는 최상위 `pins` 배열, v1은 `object.pins`
    /// 배열(모두 source control, 식별자=`package`·위치=`repositoryURL`)을 읽는다. 알 수 없는 형식은 빈 목록.
    public static func parse(_ data: Data) throws -> [ResolvedPin] {
        let value = try JSONValue.parse(data)
        guard let root = value.objectValue else { throw ConflictAnalysisError.notAnObject }
        // `pins`(v2/v3)·`object.pins`(v1) 키가 **있으면** 배열이어야 한다 — 잘못된 형태(손상·절단 lockfile)를 빈 그래프로
        // 삼켜 [OK]로 오인하지 않도록 throw한다. 두 키가 모두 없으면(의존성 없음) 빈 목록.
        if let pinsValue = root["pins"] {            // v2/v3
            guard let pins = pinsValue.arrayValue else { throw ConflictAnalysisError.malformedPin }
            return try pins.map { try pin(from: $0, v1: false) }
        }
        if let object = root["object"]?.objectValue, let pinsValue = object["pins"] { // v1
            guard let pins = pinsValue.arrayValue else { throw ConflictAnalysisError.malformedPin }
            return try pins.map { try pin(from: $0, v1: true) }
        }
        // pins 섹션이 아예 없음 = 손상·플레이스홀더(SwiftPM은 항상 pins를 씀) → 빈 그래프로 삼키지 않고 거부한다.
        throw ConflictAnalysisError.missingPinsSection
    }

    private static func pin(from value: JSONValue, v1: Bool) throws -> ResolvedPin {
        guard let object = value.objectValue else { throw ConflictAnalysisError.malformedPin }
        if v1 {
            // v1: kind 없음(전부 원격 source control), 식별자=`package`, 위치=`repositoryURL`(둘 다 필수).
            guard let identity = object["package"]?.stringValue, !identity.isEmpty,
                  let location = object["repositoryURL"]?.stringValue else { throw ConflictAnalysisError.malformedPin }
            return ResolvedPin(identity: identity.lowercased(), kind: .remoteSourceControl, location: location)
        }
        // v2/v3: `identity`·`location`은 필수 — 누락 pin을 빈 식별자로 삼켜 분석을 건너뛰지 않도록 throw(부분 생성/손상 lockfile).
        guard let rawIdentity = object["identity"]?.stringValue, !rawIdentity.isEmpty,
              let location = object["location"]?.stringValue else { throw ConflictAnalysisError.malformedPin }
        let identity = rawIdentity.lowercased()
        let kind: PinKind
        switch object["kind"]?.stringValue {
        case "remoteSourceControl": kind = .remoteSourceControl
        case "localSourceControl": kind = .localSourceControl
        case "registry": kind = .registry
        case .some(let raw): kind = .other(raw)
        case nil: kind = .remoteSourceControl   // kind 누락은 관용적으로 원격 source control로 본다.
        }
        return ResolvedPin(identity: identity, kind: kind, location: location)
    }
}

/// `Package.resolved` 파싱·충돌 분석 실패 사유(#62).
public enum ConflictAnalysisError: Error, Equatable, CustomStringConvertible {
    case notAnObject
    case malformedPin
    /// `pins`(v2/v3)·`object.pins`(v1) 섹션이 아예 없다 — SwiftPM은 의존성이 없어도 `pins: []`를 쓰므로, 섹션 부재는
    /// 손상·플레이스홀더 lockfile이다. 빈 그래프로 삼켜 [OK]로 오인하지 않도록 거부한다(보안 게이트 fail-closed, #76 리뷰).
    case missingPinsSection

    public var description: String {
        switch self {
        case .notAnObject: return "Package.resolved의 최상위가 JSON 객체가 아닙니다."
        case .malformedPin: return "Package.resolved의 pin 항목이 객체가 아닙니다."
        case .missingPinsSection: return "Package.resolved에 pins 섹션이 없습니다(손상·플레이스홀더 lockfile)."
        }
    }
}
