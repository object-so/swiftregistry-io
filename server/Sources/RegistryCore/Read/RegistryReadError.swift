/// 읽기 경로의 도메인 오류. RegistryCore가 HTTP에 비의존하도록, 의미만 표현하고
/// HTTP 표현(상태 코드·problem+json)으로의 매핑은 ``problem``으로 제공한다.
public enum RegistryReadError: Error, Sendable, Equatable {
    /// scope 구문이 유효하지 않음(SE-0292).
    case invalidScope
    /// package name 구문이 유효하지 않음.
    case invalidName
    /// version이 유효한 SemVer가 아님.
    case invalidVersion
    /// 패키지가 존재하지 않음.
    case packageNotFound
    /// 해당 버전 릴리스가 존재하지 않음.
    case versionNotFound
    /// 릴리스가 양도(yanked)됨 — 해석에서 제외(410 Gone).
    case releaseGone
    /// 소스 아카이브 아티팩트가 존재하지 않음.
    case artifactNotFound
    /// 요청한 manifest(tool-version)가 존재하지 않음.
    case manifestNotFound
    /// repo URL에 대한 식별자가 없음.
    case identifierNotFound
    /// 필수 쿼리 파라미터(`url`)가 없음.
    case missingURLParameter
    /// 입력 URL을 파싱/정규화할 수 없음.
    case invalidURL

    /// 이 오류의 RFC 9457 표현. `instance`는 호출자(API)가 요청 경로로 채운다.
    public var problem: RegistryProblem {
        var result: RegistryProblem = switch self {
        case .invalidScope:
            .badRequest(detail: "유효하지 않은 스코프입니다.")
        case .invalidName:
            .badRequest(detail: "유효하지 않은 패키지 이름입니다.")
        case .invalidVersion:
            .badRequest(detail: "유효하지 않은 버전입니다.")
        case .packageNotFound:
            .notFound(detail: "패키지를 찾을 수 없습니다.")
        case .versionNotFound:
            .notFound(detail: "해당 버전의 릴리스를 찾을 수 없습니다.")
        case .releaseGone:
            .gone(detail: "양도된(yanked) 릴리스입니다.")
        case .artifactNotFound:
            .notFound(detail: "소스 아카이브를 찾을 수 없습니다.")
        case .manifestNotFound:
            .notFound(detail: "요청한 매니페스트를 찾을 수 없습니다.")
        case .identifierNotFound:
            .notFound(detail: "해당 URL에 대한 패키지 식별자가 없습니다.")
        case .missingURLParameter:
            .badRequest(detail: "필수 쿼리 파라미터 'url'이 없습니다.")
        case .invalidURL:
            .badRequest(detail: "유효하지 않은 저장소 URL입니다.")
        }
        result.type = switch self {
        case .invalidScope, .invalidName, .invalidVersion, .missingURLParameter, .invalidURL:
            RegistryProblem.invalidReadRequestType
        case .releaseGone:
            RegistryProblem.releaseGoneType
        case .packageNotFound, .versionNotFound, .artifactNotFound, .manifestNotFound, .identifierNotFound:
            RegistryProblem.resourceNotFoundType
        }
        return result
    }
}
