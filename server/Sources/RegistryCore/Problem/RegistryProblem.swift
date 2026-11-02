/// RFC 9457 `application/problem+json` 오류 본문. 모든 레지스트리 오류 응답의 정본 표현이다.
/// RegistryCore에 두어(Vapor 비의존) 도메인 오류(``RegistryReadError``)와 API 양쪽이 구성할 수 있다.
/// nil 멤버(`detail`/`instance`)는 인코딩에서 생략된다(합성 Encoder의 `encodeIfPresent`).
public struct RegistryProblem: Codable, Sendable, Equatable {
    // Explicit domain handlers use these identities; HTTP status alone does not establish provenance.
    public static let resourceNotFoundType = "tag:swiftregistry.io,2026-10-16:registry-resource-not-found"
    public static let invalidReadRequestType = "tag:swiftregistry.io,2026-10-16:registry-invalid-request"
    public static let releaseGoneType = "tag:swiftregistry.io,2026-10-16:registry-release-gone"

    /// 문제 유형 URI. 특정 유형이 없으면 `about:blank`(상태 코드가 의미를 결정).
    public var type: String
    /// 사람이 읽는 짧은 요약(상태 코드의 표준 사유구).
    public var title: String
    /// HTTP 상태 코드.
    public var status: Int
    /// 이 발생에 대한 사람이 읽는 설명(선택). **시크릿/내부 정보를 담지 않는다.**
    public var detail: String?
    /// 이 발생을 식별하는 URI(선택, 보통 요청 경로).
    public var instance: String?

    public init(
        type: String = "about:blank",
        title: String,
        status: Int,
        detail: String? = nil,
        instance: String? = nil
    ) {
        self.type = type
        self.title = title
        self.status = status
        self.detail = detail
        self.instance = instance
    }

    public static func badRequest(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Bad Request", status: 400, detail: detail, instance: instance)
    }

    public static func unauthorized(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Unauthorized", status: 401, detail: detail, instance: instance)
    }

    public static func forbidden(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Forbidden", status: 403, detail: detail, instance: instance)
    }

    public static func notFound(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Not Found", status: 404, detail: detail, instance: instance)
    }

    public static func notAcceptable(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Not Acceptable", status: 406, detail: detail, instance: instance)
    }

    /// 발행 충돌 — 같은 (scope, name, version)이 이미 존재(불변 아티팩트 재발행 금지).
    public static func conflict(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Conflict", status: 409, detail: detail, instance: instance)
    }

    public static func gone(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Gone", status: 410, detail: detail, instance: instance)
    }

    /// 업로드가 한도를 초과(아카이브/비압축 총량/파일 수/압축비 — zip-bomb·과대 업로드 차단).
    public static func payloadTooLarge(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Payload Too Large", status: 413, detail: detail, instance: instance)
    }

    public static func unsupportedMediaType(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Unsupported Media Type", status: 415, detail: detail, instance: instance)
    }

    public static func rangeNotSatisfiable(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Range Not Satisfiable", status: 416, detail: detail, instance: instance)
    }

    /// 입력이 구조적으로 유효하지 않음(손상 ZIP·Zip Slip·심볼릭 링크·암호화·Package.swift 누락/형식오류 등).
    public static func unprocessableEntity(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Unprocessable Entity", status: 422, detail: detail, instance: instance)
    }

    /// 내부 정보를 노출하지 않는 일반 500.
    public static func internalServerError(instance: String? = nil) -> RegistryProblem {
        .init(title: "Internal Server Error", status: 500, detail: nil, instance: instance)
    }

    /// 서비스 일시 비활성(예: 토큰 발급에 필요한 pepper 미구성) — 구성 미비를 알리는 일반 503.
    /// detail은 운영 misconfig를 함의하지 않게 한다(운영은 pepper 없으면 부팅이 중단되므로 dev/test 상태).
    public static func serviceUnavailable(detail: String? = nil, instance: String? = nil) -> RegistryProblem {
        .init(title: "Service Unavailable", status: 503, detail: detail, instance: instance)
    }
}
