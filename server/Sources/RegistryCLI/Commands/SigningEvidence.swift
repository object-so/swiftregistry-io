import ArgumentParser
import AsyncHTTPClient
import Foundation
import NIOCore
import NIOPosix
import RegistryCore

struct SigningEvidence: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "evidence", abstract: "릴리스의 서명과 공급망 요약을 조회한다.")

    @Argument(help: "패키지 식별자 scope.name.") var package: String
    @Argument(help: "조회할 릴리스 버전.") var version: String
    @Option(help: "HTTPS 레지스트리 주소. 생략하면 REGISTRY_BASE_URL을 사용한다.") var registryURL: String?
    @Flag(help: "JSON으로 출력한다.") var json = false

    private static let notice = "서명은 무결성과 서명자 확인에 쓰입니다. 악성 코드 검사는 별도이며 서명 키와 CI 권한을 보호해야 합니다. 스캐너 장애나 오래된 DB는 최신 취약점을 놓칠 수 있습니다. 정책 판정의 기준 시점은 발행 당시입니다."

    private struct Evidence: Codable {
        let publishAuthorization: ReleasePublishAuthorization?
        let provenanceVerified: Bool
        let sbomLinked: Bool
        let policyEvaluation: ReleasePolicyEvaluation?
    }

    private struct ReleaseResponse: Decodable {
        struct Resource: Decodable {
            struct Signature: Decodable {
                let signatureBase64Encoded: String
                let signatureFormat: String
            }

            let name: String
            let signing: Signature?
        }

        let id: PackageIdentifier
        let version: String
        let resources: [Resource]
        let supplyChain: Evidence?
    }

    private struct Report: Encodable {
        let id: PackageIdentifier
        let version: String
        let cmsRecorded: Bool
        let supplyChain: Evidence?

        enum CodingKeys: String, CodingKey { case id, version, cmsRecorded, supplyChain, supplyChainNotice }

        func encode(to encoder: any Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(id, forKey: .id)
            try fields.encode(version, forKey: .version)
            try fields.encode(cmsRecorded, forKey: .cmsRecorded)
            try fields.encode(supplyChain, forKey: .supplyChain)
            try fields.encode(SigningEvidence.notice, forKey: .supplyChainNotice)
        }
    }

    func run() async throws {
        try await execute(environment: ProcessInfo.processInfo.environment,
            send: { try await Self.fetch($0, token: $1) }, output: { print($0) })
    }

    func execute(environment: [String: String], send: (URL, String?) async throws -> Data, output: (String) -> Void) async throws {
        guard let id = try? PackageIdentifier(package), let release = try? SemanticVersion(version) else {
            throw ValidationError("패키지 식별자와 릴리스 버전을 확인하세요.")
        }
        guard let base = registryURL ?? environment["REGISTRY_BASE_URL"],
              var url = URLComponents(string: base.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", url.port.map({ (1...65_535).contains($0) }) ?? true else {
            throw ValidationError("HTTPS 레지스트리 주소를 지정하세요.")
        }
        url.path = "/\(id.scope.value)/\(id.name.value)/\(release.precedenceDescription)"
        url.queryItems = [.init(name: "include", value: "supply-chain")]
        guard let endpoint = url.url else { throw ValidationError("HTTPS 레지스트리 주소가 유효하지 않습니다.") }

        let token = environment["SWIFTREGISTRY_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = try await send(endpoint, token?.isEmpty == false ? token : nil)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(ReleaseResponse.self, from: bytes), response.id == id,
              (try? SemanticVersion(response.version))?.precedenceDescription == release.precedenceDescription else {
            throw ValidationError("레지스트리가 요청한 릴리스의 유효한 응답을 반환하지 않았습니다.")
        }
        let cms = response.resources.contains {
            $0.name == "source-archive" && $0.signing?.signatureFormat == "cms-1.0.0"
                && $0.signing?.signatureBase64Encoded.isEmpty == false
        }
        let report = Report(id: id, version: release.precedenceDescription, cmsRecorded: cms, supplyChain: response.supplyChain)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if json {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            output(String(decoding: try encoder.encode(report), as: UTF8.self))
            return
        }

        output("\(report.id)@\(report.version)")
        output("CMS 서명 기록 \(cms ? "있음" : "없음")")
        output(Self.notice)
        guard let evidence = report.supplyChain else {
            output("공급망 요약을 확인할 수 없습니다.")
            return
        }
        output("발행 자격 "+(evidence.publishAuthorization?.rawValue ?? "미기록"))
        output("검증된 출처 증명 \(evidence.provenanceVerified ? "있음" : "없음")")
        output("연결된 SBOM \(evidence.sbomLinked ? "있음" : "없음")")
        if let policy = evidence.policyEvaluation {
            let at = ISO8601DateFormatter().string(from: policy.evaluatedAt)
            output("발행 시 정책 판정 \(policy.decision.rawValue) (\(at))")
            output("발행 시 OSV 검사 범위 \(policy.osvCoverage?.rawValue ?? "미기록")")
        } else {
            output("기록된 발행 시 정책 판정이 없습니다.")
        }
    }

    static func fetch(_ url: URL, token: String?, configuration: HTTPClient.Configuration = .init()) async throws -> Data {
        var configuration = configuration
        configuration.redirectConfiguration = .disallow
        configuration.timeout = .init(connect: .seconds(5), read: .seconds(5))
        let client = HTTPClient(eventLoopGroup: MultiThreadedEventLoopGroup.singleton, configuration: configuration)
        do {
            var request = HTTPClientRequest(url: url.absoluteString)
            request.headers.add(name: "Accept", value: "application/vnd.swift.registry.v1+json")
            if let token { request.headers.add(name: "Authorization", value: "Bearer \(token)") }
            let deadline = NIODeadline.now() + TimeAmount.seconds(10)
            let response = try await client.execute(request, deadline: deadline)
            guard response.status == .ok else {
                throw ValidationError("레지스트리가 HTTP \(response.status.code)를 반환했습니다.")
            }
            let body = try await response.body.collect(upTo: 1_048_576)
            try await client.shutdown()
            return Data(body.readableBytesView)
        } catch {
            try? await client.shutdown()
            if let validation = error as? ValidationError { throw validation }
            throw ValidationError("레지스트리 응답을 받을 수 없거나 허용된 크기를 초과했습니다.")
        }
    }
}
