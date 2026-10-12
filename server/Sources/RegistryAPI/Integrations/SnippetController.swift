import RegistryCore
import Vapor

/// CI·통합 스니펫 생성(대시보드 경로). 저장하는 것이 없는 순수 변환이다 — 검증과 본문 생성은 전부
/// ``CISnippetGenerator`` 가 하고, 여기서는 요청을 그 입력으로 옮기기만 한다.
struct SnippetController: RouteCollection {
    /// 요청 본문의 상한. 필드가 모두 짧은 식별자·경로라 넉넉하다.
    static let problemTypePrefix = "urn:swiftregistry:problem:ci-snippet:"
    static let maxBodyBytes = 4096

    func boot(routes: any RoutesBuilder) throws {
        routes.grouped(SessionGuard())
            .on(.POST, "api", "integrations", "snippets", body: .collect(maxSize: ByteCount(integerLiteral: Self.maxBodyBytes)),
                use: generate)
    }

    struct SnippetRequest: Content {
        struct Signing: Content {
            var certificatePath: String?
            var keyPath: String?
            var verificationEnabled: Bool?
        }

        var platform: CIPlatform
        var authMode: CIAuthMode
        var registryURL: String
        var scope: String?
        var tenant: String?
        var packagePath: String?
        var xcodeProjectPath: String?
        var signing: Signing?
    }

    struct SnippetResponse: Content {
        struct Caveat: Content {
            /// 바뀌지 않는 식별자. 화면이 자기 로케일의 문구를 고르는 데 쓴다.
            let code: String
            /// 번역이 없을 때 쓰는 한국어 원문.
            let message: String
            /// 번역문의 `{이름}` 자리에 넣을 값(예: 시크릿 변수 이름).
            let parameters: [String: String]
        }

        struct Snippet: Content {
            let fileName: String
            let format: String
            let body: String
            let caveats: [Caveat]
        }

        let snippets: [Snippet]
    }

    func generate(_ req: Request) async throws -> Response {
        _ = try OrgController.actor(req)
        // 이미 수집된 본문(테스트·내부 전달)은 경로의 수집 상한을 지나지 않으므로 크기를 직접 확인한다.
        guard (req.body.data?.readableBytes ?? 0) <= Self.maxBodyBytes else {
            throw RegistryAbort(.payloadTooLarge(detail: "요청 본문이 크기 상한을 초과했습니다.", instance: req.url.path))
        }
        try AuthController.requireJSON(req)
        let request: SnippetRequest
        do { request = try req.content.decode(SnippetRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }

        let snippets: [CISnippet]
        do {
            let signing = try request.signing.map {
                try CISigningOptions(certificatePath: $0.certificatePath, keyPath: $0.keyPath,
                                     verificationEnabled: $0.verificationEnabled ?? false)
            }
            snippets = try CISnippetGenerator.generate(CISnippetInput(
                platform: request.platform, authMode: request.authMode, registryURL: request.registryURL,
                scope: request.scope, tenant: request.tenant, packagePath: request.packagePath,
                xcodeProjectPath: request.xcodeProjectPath, signing: signing))
        } catch {
            // 입력 값을 되비추지 않는다 — 어느 필드가 틀렸는지만 Core 의 문구로 알린다.
            // `type` 의 마지막 마디는 바뀌지 않는 식별자다(화면이 자기 로케일의 문구를 고른다). `detail` 은 한국어 원문.
            let detail = (error as? CISnippetError)?.description ?? "CI 스니펫 입력이 유효하지 않습니다."
            let field = (error as? CISnippetError)?.field ?? .input
            throw RegistryAbort(.init(type: Self.problemTypePrefix + field.rawValue, title: "Unprocessable Entity",
                                      status: 422, detail: detail, instance: req.url.path))
        }

        let response = Response(status: .ok)
        try response.content.encode(SnippetResponse(snippets: snippets.map {
            .init(fileName: $0.fileName, format: $0.format.rawValue, body: $0.body,
                  caveats: $0.caveats.map { .init(code: $0.code, message: $0.message, parameters: $0.parameters) })
        }))
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }
}
