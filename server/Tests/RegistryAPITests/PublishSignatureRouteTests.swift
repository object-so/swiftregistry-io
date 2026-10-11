import NIOCore
import RegistryCore
import RegistryTestSupport
import XCTVapor
@testable import RegistryAPI

final class PublishSignatureRouteTests: XCTestCase {
    private static let archiveBase64 = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="
    private static var archive: [UInt8] { Array(Data(base64Encoded: archiveBase64)!) }
    private static let org = UUID()

    actor Store: PublishStore {
        let material: PublishSigningMaterial
        private(set) var inputs: [PublishInput] = []
        init(_ chain: PackageSignatureTestCertificates) { material = .init(trustRoots: [chain.root], keyStatuses: [:]) }
        func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
            guard identity.organizationID == PublishSignatureRouteTests.org else { throw PublishStoreError.scopeForbidden }
        }
        func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial {
            try await reserve(coordinates, identity: identity)
            return material
        }
        func publish(_ input: PublishInput) async throws { inputs.append(input) }
        var last: PublishInput? { inputs.last }
        var count: Int { inputs.count }
    }

    struct SignatureStore: SigningManaging {
        let publish: Store
        func requireAccess(org: UUID, caller: UUID, write: Bool) async throws {
            guard org == PublishSignatureRouteTests.org else { throw SigningStoreError.notFound }
        }
        func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse {
            try await requireAccess(org: org, caller: caller, write: false)
            guard let input = await publish.last, input.coordinates.scope.value == scope,
                  input.coordinates.name.value == name, input.coordinates.version.precedenceDescription == version else { throw SigningStoreError.notFound }
            let record = input.signature.map { ReleaseSignatureRecord(releaseID: UUID(), format: $0.format, archiveSignature: $0.archive, metadataSignature: $0.metadata, signer: $0.signer) }
            return ReleaseSignatureResponse(record)
        }
        func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> (response: SigningCertificateResponse, replaced: Bool) { throw SigningStoreError.notFound }
        func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse] { throw SigningStoreError.notFound }
        func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse { throw SigningStoreError.notFound }
        func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse { throw SigningStoreError.notFound }
        func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse] { throw SigningStoreError.notFound }
        func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse { throw SigningStoreError.notFound }
    }

    private func withApp(_ body: (Application, Store, InMemoryArtifactStore, PackageSignatureTestCertificates, CapturingAuditLog) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let chain = try PackageSignatureTestCertificates(intermediate: true)
        let store = Store(chain)
        let artifacts = InMemoryArtifactStore()
        let audit = CapturingAuditLog()
        do {
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            app.publishAuthenticatorFactory = { _ in PublishRouteTests.StubAuthenticator(identity: .init(organizationID: Self.org, actorLabel: "ci", scopes: [.write])) }
            app.publishStoreFactory = { _ in store }
            app.artifactStoreFactory = { _ in artifacts }
            app.auditLogFactory = { _ in audit }
            app.tokenHasher = MirrorRouteTests.testHasher()
            app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: MirrorRouteTests.actor()) }
            app.signingStoreFactory = { _ in SignatureStore(publish: store) }
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PublishController(signingValidation: .init(now: { PackageSignatureTestCertificates.time })))
            try registry.register(collection: PackageController())
            try app.register(collection: SigningController())
            try await body(app, store, artifacts, chain, audit)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    private func encode(_ req: inout XCTHTTPRequest, format: String? = nil, signature: [UInt8]? = nil,
                        metadata: [UInt8]? = nil, metadataSignature: [UInt8]? = nil, base64: Bool = false) {
        req.headers.bearerAuthorization = .init(token: "test")
        req.headers.contentType = .init(type: "multipart", subType: "form-data", parameters: ["boundary": "signature-test"])
        if let format { req.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: format) }
        var buffer = ByteBuffer()
        func part(_ name: String, _ bytes: [UInt8], encoded: Bool = false) {
            buffer.writeString("--signature-test\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n")
            if encoded { buffer.writeString("Content-Transfer-Encoding: base64\r\n") }
            buffer.writeString("\r\n")
            if encoded { buffer.writeString(Data(bytes).base64EncodedString()) } else { buffer.writeBytes(bytes) }
            buffer.writeString("\r\n")
        }
        part("source-archive", Self.archive)
        if let signature { part("source-archive-signature", signature, encoded: base64) }
        if let metadata { part("metadata", metadata) }
        if let metadataSignature { part("metadata-signature", metadataSignature, encoded: base64) }
        buffer.writeString("--signature-test--\r\n")
        req.body = buffer
    }

    func testSignedPublishStatusAndReadResponses() async throws {
        try await withApp { app, store, _, chain, _ in
            let signature = try chain.sign(Self.archive)
            let metadata = Array("{\"description\":\"테스트\"}".utf8)
            let metadataSignature = try chain.sign(metadata)
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: signature, metadata: metadata, metadataSignature: metadataSignature, base64: true)
            }) { res async in XCTAssertEqual(res.status, .created) }
            let last = await store.last
            let input = try XCTUnwrap(last)
            XCTAssertEqual(input.signature?.archive, Data(signature))
            XCTAssertEqual(input.signature?.metadata, Data(metadataSignature))
            XCTAssertEqual(input.signature?.signer.fingerprint, chain.signer.fingerprint)
            try await app.test(.GET, "api/orgs/\(Self.org)/packages/acme/tool/releases/1.0.0/signature", beforeRequest: SigningRouteTests.session) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let status = try res.content.decode(ReleaseSignatureResponse.self)
                XCTAssertTrue(status.publisherSignature.present)
                XCTAssertEqual(status.publisherSignature.signerFingerprint, chain.signer.fingerprint)
                XCTAssertEqual(status.publisherSignature.signerPublicKeyFingerprint, chain.signer.publicKeyFingerprint)
                XCTAssertFalse(status.registryAttestation.present)
            }
            let signing = ResourceSigning(signatureBase64Encoded: Data(signature).base64EncodedString(), signatureFormat: "cms-1.0.0")
            let query = InMemoryPackageQuery(packages: [.init(scope: "acme", name: "tool", canonicalURL: "https://github.com/acme/tool",
                releases: [.init(version: "1.0.0", isYanked: false, createdAt: PackageSignatureTestCertificates.time,
                    sourceArchive: .init(sha256Hex: input.checksum, byteSize: Int64(input.byteSize)), sourceArchiveStorageKey: input.storageKey, manifests: [], signing: signing)])])
            app.packageQueryFactory = { _ in query }
            try await app.test(.GET, "acme/tool/1.0.0") { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as! [String: Any]
                let resources = json["resources"] as! [[String: Any]]
                let returned = resources[0]["signing"] as! [String: String]
                XCTAssertEqual(returned["signatureBase64Encoded"], signing.signatureBase64Encoded)
                XCTAssertEqual(returned["signatureFormat"], signing.signatureFormat)
            }
            for range in [nil, "bytes=0-9"] as [String?] {
                try await app.test(.GET, "acme/tool/1.0.0.zip", beforeRequest: { req in
                    if let range { req.headers.replaceOrAdd(name: .range, value: range) }
                }) { res async in
                    XCTAssertEqual(res.status, range == nil ? .ok : .partialContent)
                    XCTAssertEqual(res.headers.first(name: "X-Swift-Package-Signature-Format"), "cms-1.0.0")
                    XCTAssertEqual(res.headers.first(name: "X-Swift-Package-Signature"), signing.signatureBase64Encoded)
                    XCTAssertEqual(res.headers.first(name: .eTag), "\"\(input.checksum)\"")
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "public, max-age=60")
                }
            }
        }
    }

    func testUnsignedAndInvalidSignaturePairs() async throws {
        try await withApp { app, store, artifacts, chain, audit in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.encode(&$0) }) { res async in XCTAssertEqual(res.status, .created) }
            let unsigned = await store.last
            XCTAssertNil(unsigned?.signature)
            let good = try chain.sign(Self.archive)
            let cases: [(String?, [UInt8]?, [UInt8]?, [UInt8]?, HTTPResponseStatus)] = [
                ("cms-1.0.0", nil, nil, nil, .unprocessableEntity),
                (nil, good, nil, nil, .unprocessableEntity),
                ("cms-2.0.0", good, nil, nil, .unprocessableEntity),
                ("cms-1.0.0", try chain.sign([1, 2, 3]), nil, nil, .unprocessableEntity),
                ("cms-1.0.0", good, nil, try chain.sign([1]), .unprocessableEntity),
                ("cms-1.0.0", good, [1], try chain.sign([2]), .unprocessableEntity),
                ("cms-1.0.0", Array(repeating: 0, count: 65_537), nil, nil, .payloadTooLarge),
            ]
            for (format, signature, metadata, metadataSignature, expected) in cases {
                try await app.test(.PUT, "acme/tool/2.0.0", beforeRequest: { req in
                    self.encode(&req, format: format, signature: signature, metadata: metadata, metadataSignature: metadataSignature)
                }) { res async in XCTAssertEqual(res.status, expected) }
            }
            let count = await store.count
            XCTAssertEqual(count, 1)
            let putCount = await artifacts.putCount
            XCTAssertEqual(putCount, 1)
            let records = await audit.records
            XCTAssertEqual(records.count, cases.count)
            XCTAssertTrue(records.allSatisfy { $0.subject == "acme/tool@2.0.0" && !$0.detail!.contains("BEGIN CERTIFICATE") })
            XCTAssertTrue(records.contains { $0.detail?.contains("signature=invalidSignature;signer=\(chain.signer.fingerprint)") == true })
        }
    }
}
