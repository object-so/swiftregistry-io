import Vapor
import RegistryCore

// MARK: - 표현(suffix) 강제

extension Request {
    /// 이 엔드포인트가 제공하는 표현(suffix)을 클라이언트가 수용하는지 강제한다. 협상 미들웨어는
    /// API **버전**만 검증하므로(표현은 핸들러 책임), 미수용 시 415로 던진다(SE-0292 §3.5의
    /// unsupported-media-type 의미). `ProblemErrorMiddleware`가 problem+json으로 렌더한다.
    func requireRegistryRepresentation(_ suffix: RegistrySuffix) throws {
        guard registryAccept.accepts(suffix) else {
            throw RegistryAbort(.unsupportedMediaType(
                detail: "이 엔드포인트는 \(suffix.responseMediaType) 표현만 제공합니다.",
                instance: url.path
            ))
        }
    }
}

// MARK: - JSON 응답 빌더

enum RegistryResponseFactory {
    /// 절대 URL의 슬래시가 이스케이프되지 않도록(`https://…`·`/scope/name` 보존) 구성한 인코더.
    /// `ProblemErrorMiddleware`와 동일 정책.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }

    /// SE-0292 §4.2 `publishedAt` 직렬화용 ISO 8601 datetime(예: `2023-02-16T04:00:00Z`).
    /// SwiftPM 6.1의 디코더는 소수 초를 거부해 해소 전체가 실패하므로 초 단위로 쓴다(#535).
    static func iso8601String(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// `Encodable` 값을 구체 `application/json` 본문으로 직렬화한 응답. `Content-Version`/`Vary`는
    /// 협상 미들웨어가 응답 경로에서 스탬프하므로 여기서 설정하지 않는다(Content-Length는 프레임워크가
    /// 버퍼 본문에서 채운다).
    static func json<T: Encodable>(_ value: T, status: HTTPResponseStatus = .ok) throws -> Response {
        try response(body: encoder().encode(value), status: status)
    }

    /// `GET /{scope}/{name}` 목록 본문을 **버전 키 순서를 보존**하며 직렬화한다. Foundation JSONEncoder의
    /// keyed container는 동적 키 순서를 보존하지 않으므로, 정렬된 (version, entry)에서 version 키 레벨을
    /// 수동 조립한다(각 entry는 JSONEncoder로 인코딩). version 키는 SemVer precedence 정규형이라
    /// `[0-9A-Za-z.-]`뿐이어서 JSON 이스케이프가 불필요하다.
    static func releaseList(_ releases: [(version: String, entry: ReleaseListEntry)], id: String, status: HTTPResponseStatus = .ok) throws -> Response {
        let enc = encoder()
        var json = Data(#"{"releases":{"#.utf8)
        for (index, pair) in releases.enumerated() {
            if index > 0 { json.append(0x2C) }                 // ,
            json.append(Data("\"\(pair.version)\":".utf8))     // "1.0.0":
            json.append(try enc.encode(pair.entry))
        }
        json.append(Data(#"},"metadata":"#.utf8))
        json.append(try enc.encode(["id": id]))
        json.append(0x7D)
        return try response(body: json, status: status)
    }

    /// metadata는 검증한 객체 원문을 그대로 삽입한다(서명된 바이트 보존).
    static func releaseMetadata(_ body: ReleaseMetadataBody) throws -> Response {
        var data = try encoder().encode(body)
        data.removeLast() // 최상위 객체 닫는 중괄호
        data.append(Data(",\"metadata\":".utf8))
        data.append(Data(body.metadata.rawJSON.utf8))
        data.append(0x7D)
        return try response(body: data, status: .ok)
    }

    private static func response(body: Data, status: HTTPResponseStatus) throws -> Response {
        let response = Response(status: status)
        response.headers.replaceOrAdd(name: .contentType, value: RegistrySuffix.json.responseMediaType)
        response.body = .init(data: body)
        return response
    }

    /// 매니페스트 본문을 `text/x-swift`로 직렬화한 응답(SE-0292 §4.3). `Content-Disposition: attachment;
    /// filename="..."`로 실제 파일명을 노출하고, Content-Length는 프레임워크가 버퍼 본문에서 채운다.
    /// `filename`은 SwiftPM 인식 형식(`Package.swift`/`Package@swift-X.swift`)으로 ASCII뿐이라 인용부호
    /// 인젝션이 없다(저장 시 CHECK로 보장).
    static func manifest(text: String, filename: String) -> Response {
        let response = Response(status: .ok)
        response.headers.replaceOrAdd(name: .contentType, value: RegistrySuffix.swift.responseMediaType)
        response.headers.replaceOrAdd(name: .contentDisposition, value: "attachment; filename=\"\(filename)\"")
        response.body = .init(string: text)
        return response
    }
}

// MARK: - SE-0292 wire DTO(라우트 소유)

/// `releases[version]` 값. `url`은 항상 emit, `problem`은 yanked일 때만(nil은 키 누락으로 직렬화).
struct ReleaseListEntry: Encodable {
    let url: String
    let problem: InlineProblem?
}

/// `releases[version].problem` 인라인 표현. SE-0292 §4.1 예시의 정확한 키 집합 `{status, title, detail?}`만
/// 직렬화한다(전역 problem+json의 `type`/`instance`는 제외 — 인라인 문제는 슬림 형태). 키 순서 고정.
struct InlineProblem: Encodable {
    let status: Int
    let title: String
    let detail: String?

    enum CodingKeys: String, CodingKey {
        case status
        case title
        case detail
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status, forKey: .status)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(detail, forKey: .detail)   // detail nil이면 키 생략
    }

    /// yanked 릴리스의 410 Gone 인라인 문제.
    static func gone(detail: String) -> InlineProblem {
        InlineProblem(status: 410, title: "Gone", detail: detail)
    }
}

/// 항상 `{}`로 직렬화되는 빈 객체(키는 유지, null 금지).
struct EmptyObject: Encodable {
    func encode(to encoder: Encoder) throws {
        _ = encoder.container(keyedBy: EmptyCodingKey.self)
    }
    private enum EmptyCodingKey: CodingKey {}
}

/// `GET /{scope}/{name}/{version}` 최상위 본문(SE-0292 §4.2). `publishedAt`은 옵션(ISO 8601, nil이면
/// 키 생략 — 합성 Encodable이 Optional을 encodeIfPresent로 직렬화).
struct ReleaseMetadataBody: Encodable {
    let id: String
    let version: String
    let resources: [ReleaseResourceBody]
    let metadata: ReleaseMetadata
    let publishedAt: String?
    var supplyChain: ReleaseEvidenceBody?

    enum CodingKeys: String, CodingKey {
        case id
        case version
        case resources
        case publishedAt
        case supplyChain
    }
}

struct ReleaseEvidenceBody: Encodable {
    struct Policy: Encodable {
        let decision: ReleasePolicyEvaluation.Decision
        let evaluatedAt: String
        let osvCoverage: ReleasePolicyEvaluation.OSVCoverage?
    }

    let publishAuthorization: ReleasePublishAuthorization?
    let provenanceVerified: Bool
    let sbomLinked: Bool
    let policyEvaluation: Policy?

    init(_ summary: ReleaseEvidenceSummary) {
        publishAuthorization = summary.publishAuthorization
        provenanceVerified = summary.provenanceVerified
        sbomLinked = summary.sbomLinked
        policyEvaluation = summary.policyEvaluation.map {
            .init(decision: $0.decision, evaluatedAt: RegistryResponseFactory.iso8601String($0.evaluatedAt),
                  osvCoverage: $0.osvCoverage)
        }
    }
}

/// `GET /identifiers?url=...` 최상위 본문(SE-0292 §4.5). `identifiers`는 `scope.name` 문자열 ARRAY.
struct IdentifiersBody: Encodable {
    let identifiers: [String]
}

/// `resources[]` 항목(SE-0292: name/type/checksum). `byteSize`는 §4.2 본문 필드가 아니므로 제외하고,
/// 서명된 리소스에는 SE-0391 `signing` 객체를 포함한다.
struct ReleaseResourceBody: Encodable {
    let name: String
    let type: String
    let checksum: String

    let signing: ResourceSigning?

    init(_ resource: ReleaseResource) {
        self.name = resource.name
        self.type = resource.type
        self.checksum = resource.checksum
        self.signing = resource.signing
    }
}
