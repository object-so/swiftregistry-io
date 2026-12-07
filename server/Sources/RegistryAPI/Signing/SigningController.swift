import Foundation
import RegistryCore
import Vapor

struct SigningController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let org = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id")
        let signing = org.grouped("signing")
        // 쓰기 경로의 본문은 경로에서 수집하지 않는다(`.stream`) — 수집 상한의 413 이 owner 확인보다 먼저 나가면
        // 권한 없는 호출자에게 404 대신 413 이 보인다. `decode` 가 권한 확인 뒤에 상한을 두고 수집한다.
        signing.on(.POST, "certificates", body: .stream, use: createCertificate)
        signing.get("certificates", use: listCertificates)
        signing.get("certificates", ":certificateId", use: getCertificate)
        signing.on(.PATCH, "certificates", ":certificateId", body: .stream, use: updateCertificate)
        signing.on(.POST, "certificate-requests", body: .stream, use: createCertificateRequest)
        signing.get("certificate-requests", use: listCertificateRequests)
        signing.get("certificate-requests", ":requestId", use: getCertificateRequest)
        signing.on(.POST, "certificate-requests", ":requestId", "decision", body: .stream, use: decideCertificateRequest)
        signing.on(.POST, "trust-roots", body: .stream, use: createTrustRoot)
        signing.get("trust-roots", use: listTrustRoots)
        signing.get("trust-roots", ":trustRootId", use: getTrustRoot)
        signing.delete("trust-roots", ":trustRootId", use: deleteTrustRoot)
        let policy = org.grouped("packages", ":scope", ":name", "signing-policy")
        policy.get(use: signingPolicy)
        policy.on(.PUT, body: .stream, use: updateSigningPolicy)
        policy.delete(use: deleteSigningPolicy)
        let supplyChain = org.grouped("packages", ":scope", ":name", "supply-chain-policy")
        supplyChain.get(use: supplyChainPolicy)
        supplyChain.on(.PUT, body: .stream, use: updateSupplyChainPolicy)
        supplyChain.delete(use: deleteSupplyChainPolicy)
        org.get("packages", ":scope", ":name", "releases", ":version", "signature", use: releaseSignature)
        let provenance = org.grouped("packages", ":scope", ":name", "releases", ":version", "provenance")
        provenance.get(use: listReleaseProvenance)
        provenance.on(.POST, body: .stream, use: attachProvenance)
        provenance.get(":digest", use: releaseProvenance)
        provenance.on(.PUT, ":digest", "sbom", body: .stream, use: attachSBOM)
        provenance.get(":digest", "sbom", use: releaseSBOM)
        org.on(.POST, "packages", ":scope", ":name", "release-candidates", ":version", "evidence",
               body: .stream, use: stageReleaseEvidence)
    }

    func createCertificate(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let (result, replaced) = try await store.createCertificate(org: org, caller: caller, input: await Self.decode(SigningCertificateInput.self, req))
            return try Self.response(result, status: replaced ? .ok : .created)
        }
    }
    func listCertificates(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.certificates(org: org, caller: caller, id: nil))
        }
    }
    func getCertificate(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let values = try await store.certificates(org: org, caller: caller, id: OrgController.uuidParam(req, "certificateId"))
            guard let value = values.first else { throw SigningStoreError.notFound }
            return try Self.response(value)
        }
    }
    func updateCertificate(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let input = try await Self.decode(SigningCertificatePatch.self, req, maxBytes: 1024)
            let result = try await store.updateCertificate(org: org, caller: caller, id: OrgController.uuidParam(req, "certificateId"), status: input.status)
            return try Self.response(result)
        }
    }
    func createCertificateRequest(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let result = try await store.createCertificateRequest(org: org, caller: caller,
                input: await Self.decode(SigningCertificateInput.self, req))
            return try Self.response(result, status: .created)
        }
    }

    func listCertificateRequests(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            try await Self.response(store.certificateRequests(org: org, caller: caller, id: nil))
        }
    }

    func getCertificateRequest(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let values = try await store.certificateRequests(org: org, caller: caller, id: OrgController.uuidParam(req, "requestId"))
            guard let value = values.first else { throw SigningStoreError.notFound }
            return try Self.response(value)
        }
    }

    func decideCertificateRequest(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let id = try OrgController.uuidParam(req, "requestId")
            let values = try await store.certificateRequests(org: org, caller: caller, id: id)
            guard !values.isEmpty else { throw SigningStoreError.notFound }
            let input = try await Self.decode(SigningCertificateDecisionInput.self, req, maxBytes: 1024)
            let result = try await store.decideCertificateRequest(org: org, caller: caller, id: id, decision: input.status())
            return try Self.response(result)
        }
    }

    func createTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let result = try await store.createTrustRoot(org: org, caller: caller, input: await Self.decode(SigningTrustRootInput.self, req))
            return try Self.response(result, status: .created)
        }
    }
    func listTrustRoots(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.trustRoots(org: org, caller: caller, id: nil))
        }
    }
    func getTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let values = try await store.trustRoots(org: org, caller: caller, id: OrgController.uuidParam(req, "trustRootId"))
            guard let value = values.first else { throw SigningStoreError.notFound }
            return try Self.response(value)
        }
    }
    func deleteTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            _ = try await store.deleteTrustRoot(org: org, caller: caller, id: OrgController.uuidParam(req, "trustRootId"))
            return Response(status: .noContent)
        }
    }
    func signingPolicy(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(SigningPolicyResponse(store.signingPolicy(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"))))
        }
    }
    func updateSigningPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let scope = try req.parameters.require("scope")
            let name = try req.parameters.require("name")
            // 없는 패키지는 본문 해석보다 먼저 404 로 감춘다. 쓰기는 자기 트랜잭션에서 다시 확인한다.
            _ = try await store.signingPolicy(org: org, caller: caller, scope: scope, name: name)
            let policy = try await store.updateSigningPolicy(org: org, caller: caller, scope: scope, name: name,
                input: await Self.decode(SigningPolicyInput.self, req, maxBytes: 16 * 1024))
            return try Self.response(SigningPolicyResponse(policy))
        }
    }
    func deleteSigningPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let scope = try req.parameters.require("scope")
            let name = try req.parameters.require("name")
            _ = try await store.deleteSigningPolicy(org: org, caller: caller, scope: scope, name: name)
            let response = Response(status: .noContent)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        }
    }

    func releaseSignature(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.releaseSignature(org: org, caller: caller,
                                                          scope: req.parameters.require("scope"), name: req.parameters.require("name"),
                                                          version: req.parameters.require("version")))
        }
    }

    private func supplyChainPolicy(_ req: Request) async throws -> Response {
        try await perform(req) { _, org, caller in
            let store = PackageSupplyChainPolicyStore(database: req.db, clientIP: nil)
            return try await Self.response(store.read(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name")))
        }
    }

    private func updateSupplyChainPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { _, org, caller in
            let store = PackageSupplyChainPolicyStore(database: req.db, clientIP: AuthGuard.clientIP(req))
            let input = try await Self.decode(PackageSupplyChainPolicyStore.Settings.self, req, maxBytes: 128 * 1024)
            return try await Self.response(store.replace(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"), input: input))
        }
    }

    private func deleteSupplyChainPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { _, org, caller in
            let store = PackageSupplyChainPolicyStore(database: req.db, clientIP: AuthGuard.clientIP(req))
            _ = try await store.replace(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"), input: nil)
            return Response(status: .noContent, headers: ["Cache-Control": "private, no-store"])
        }
    }

    private func stageReleaseEvidence(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { _, org, caller in
            guard let configuration = req.application.releaseProvenance else { throw SigningStoreError.notFound }
            let store = ReleaseProvenanceStore(database: req.db, clientIP: AuthGuard.clientIP(req))
            let body = try await Self.decode(ReleaseProvenanceStore.CandidateEvidenceInput.self, req, maxBytes: 7 * 1_048_576)
            let result = try await store.stage(org: org, caller: caller, release: provenanceCoordinates(req),
                input: body, configuration: configuration)
            return try Self.response(result.receipt, status: result.created ? .created : .ok)
        }
    }

    private func attachProvenance(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { _, org, caller in
            guard let configuration = req.application.releaseProvenance else { throw SigningStoreError.notFound }
            let store = ReleaseProvenanceStore(database: req.db, clientIP: AuthGuard.clientIP(req))
            let result = try await store.submit(org: org, caller: caller, release: provenanceCoordinates(req),
                document: Self.provenanceBody(req, limit: BuildProvenance.maximumEnvelopeBytes), configuration: configuration)
            return try Self.response(result.receipt, status: result.created ? .created : .ok)
        }
    }

    private func attachSBOM(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { _, org, caller in
            guard let configuration = req.application.releaseProvenance else { throw SigningStoreError.notFound }
            let store = ReleaseProvenanceStore(database: req.db, clientIP: AuthGuard.clientIP(req))
            let result = try await store.submitSBOM(org: org, caller: caller, release: provenanceCoordinates(req),
                provenanceDigest: provenanceDigest(req), document: Self.provenanceBody(req, limit: CycloneDXEvidence.maximumDocumentBytes),
                configuration: configuration)
            return try Self.response(result.receipt, status: result.created ? .created : .ok)
        }
    }

    private func listReleaseProvenance(_ req: Request) async throws -> Response {
        try await perform(req) { _, org, caller in
            guard req.application.releaseProvenance != nil else { throw SigningStoreError.notFound }
            let store = ReleaseProvenanceStore(database: req.db, clientIP: nil)
            let inventory = try await store.inventory(org: org, caller: caller, release: provenanceCoordinates(req))
            return try Self.response(inventory)
        }
    }

    private func releaseProvenance(_ req: Request) async throws -> Response {
        try await readProvenanceDocument(req, sbom: false)
    }

    private func releaseSBOM(_ req: Request) async throws -> Response {
        try await readProvenanceDocument(req, sbom: true)
    }

    private func readProvenanceDocument(_ req: Request, sbom: Bool) async throws -> Response {
        try await perform(req) { _, org, caller in
            guard req.application.releaseProvenance != nil else { throw SigningStoreError.notFound }
            let store = ReleaseProvenanceStore(database: req.db, clientIP: nil)
            let document = try await store.document(org: org, caller: caller, release: provenanceCoordinates(req),
                digest: provenanceDigest(req), sbom: sbom)
            return Response(status: .ok, headers: ["Cache-Control": "private, no-store", "Content-Type": "application/json",
                "Content-Disposition": "attachment"], body: .init(data: document))
        }
    }

    private static func provenanceBody(_ req: Request, limit: Int) async throws -> Data {
        try AuthController.requireJSON(req)
        let body = try await req.body.collect(max: limit).get()
        guard let body, body.readableBytes <= limit else { throw Abort(.payloadTooLarge) }
        return Data(body.readableBytesView)
    }

    private func provenanceDigest(_ req: Request) throws -> String {
        let digest = try req.parameters.require("digest")
        guard digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw SigningStoreError.notFound
        }
        return digest
    }

    private func provenanceCoordinates(_ req: Request) throws -> ReleaseProvenanceStore.Coordinates {
        try .init(scope: req.parameters.require("scope"), name: req.parameters.require("name"),
                  version: req.parameters.require("version"))
    }

    /// - Parameter write: owner 전용 작업이면 true. `operation` 은 본문·하위 경로 값을 해석하므로, 그 전에 권한을 확인한다 —
    ///   권한 없는 호출자에게는 입력이 맞든 틀리든 404 가 나간다.
    private func perform(_ req: Request, write: Bool = false,
                         _ operation: (any SigningManaging, UUID, UUID) async throws -> Response) async throws -> Response {
        let actor = try OrgController.actor(req)
        let org = try OrgController.uuidParam(req, "id")
        guard let store = req.application.signingStoreFactory?(req) else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
        do {
            try await store.requireAccess(org: org, caller: actor.userID, write: write)
            return try await operation(store, org, actor.userID)
        }
        catch let error as SigningStoreError {
            let problem: RegistryProblem
            switch error {
            case .notFound: problem = .notFound(detail: "서명 리소스를 찾을 수 없습니다.", instance: req.url.path)
            case .conflict: problem = .conflict(detail: "서명 리소스의 현재 상태와 요청이 충돌합니다.", instance: req.url.path)
            case .invalidInput: problem = .unprocessableEntity(detail: "서명 관리 입력이 유효하지 않습니다.", instance: req.url.path)
            case .limitExceeded: problem = .unprocessableEntity(detail: "서명 관리 항목의 수 상한을 넘었습니다.", instance: req.url.path)
            }
            throw RegistryAbort(problem)
        }
    }
    static func decode<T: Content>(_ type: T.Type, _ req: Request, maxBytes: Int = 128 * 1024) async throws -> T {
        // 이미 수집된 본문(테스트·내부 전달)은 `collect(max:)` 가 상한을 보지 않고 돌려주므로 크기를 직접 확인한다.
        let tooLarge = RegistryAbort(.payloadTooLarge(detail: "요청 본문이 크기 상한을 초과했습니다.", instance: req.url.path))
        let body: ByteBuffer?
        do { body = try await req.body.collect(max: maxBytes).get() }
        catch let error as any AbortError where error.status == .payloadTooLarge { throw tooLarge }
        guard (body?.readableBytes ?? 0) <= maxBytes else { throw tooLarge }
        try AuthController.requireJSON(req)
        do { return try req.content.decode(type) }
        catch let error as SigningStoreError { throw error }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }
    }
    static func response<T: Content>(_ value: T, status: HTTPResponseStatus = .ok) throws -> Response {
        let response = Response(status: status)
        try response.content.encode(value)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }
}
