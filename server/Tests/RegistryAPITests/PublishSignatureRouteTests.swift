import Fluent
import FluentPostgresDriver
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
        var policy: AllowedSignerPolicy?
        var policyAfterPreflight: AllowedSignerPolicy?
        let material: PublishSigningMaterial
        private(set) var inputs: [PublishInput] = []
        init(_ chain: PackageSignatureTestCertificates, extraRoots: [TrustRoot] = []) {
            material = .init(trustRoots: [chain.root] + extraRoots, keyStatuses: [:])
        }
        func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
            guard identity.organizationID == PublishSignatureRouteTests.org else { throw PublishStoreError.scopeForbidden }
        }
        func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial {
            try await reserve(coordinates, identity: identity)
            return material
        }
        func setPolicy(_ policy: AllowedSignerPolicy?, afterPreflight: AllowedSignerPolicy? = nil) {
            self.policy = policy; policyAfterPreflight = afterPreflight
        }
        func checkSigningPolicy(_ coordinates: PublishCoordinates, identity: PublishIdentity, signer: SigningCertificate?) async throws -> SigningPolicyEvaluation {
            try await reserve(coordinates, identity: identity)
            let result = AllowedSignerPolicyEvaluator.evaluate(policy, signer: signer)
            if case let .reject(reason) = result { throw PublishStoreError.signingPolicyRejected(reason) }
            if let policyAfterPreflight { policy = policyAfterPreflight }
            return result
        }
        func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation {
            try await storingArchive()
            let result = AllowedSignerPolicyEvaluator.evaluate(policy, signer: input.signature?.signer)
            if case let .reject(reason) = result { throw PublishStoreError.signingPolicyRejected(reason) }
            inputs.append(input)
            return result
        }
        var last: PublishInput? { inputs.last }
        var count: Int { inputs.count }
    }

    struct SignatureStore: SigningManaging {
        let publish: Store
        func requireAccess(org: UUID, caller: UUID, write: Bool) async throws {
            guard org == PublishSignatureRouteTests.org else { throw SigningStoreError.notFound }
        }
        func signingPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? { throw SigningStoreError.notFound }
        func updateSigningPolicy(org: UUID, caller: UUID, scope: String, name: String, input: SigningPolicyInput) async throws -> AllowedSignerPolicy { throw SigningStoreError.notFound }
        func deleteSigningPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? { throw SigningStoreError.notFound }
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
        func createCertificateRequest(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> SigningCertificateRequestResponse { throw SigningStoreError.notFound }
        func certificateRequests(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateRequestResponse] { throw SigningStoreError.notFound }
        func decideCertificateRequest(org: UUID, caller: UUID, id: UUID, decision: SigningApprovalStatus) async throws -> SigningCertificateRequestResponse { throw SigningStoreError.notFound }
        func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse { throw SigningStoreError.notFound }
        func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse] { throw SigningStoreError.notFound }
        func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse { throw SigningStoreError.notFound }
    }

    private func withApp(extraRoots: [TrustRoot] = [],
                         _ body: (Application, Store, InMemoryArtifactStore, PackageSignatureTestCertificates, CapturingAuditLog) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let chain = try PackageSignatureTestCertificates(intermediate: true)
        let store = Store(chain, extraRoots: extraRoots)
        let artifacts = InMemoryArtifactStore()
        let audit = CapturingAuditLog()
        do {
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            app.publishAuthenticatorFactory = { _ in PublishRouteTests.StubAuthenticator(identity: .init(organizationID: Self.org, actorLabel: "ci", organizationLabel: "signing-test", scopes: [.write])) }
            app.publishStoreFactory = { _ in store }
            app.artifactStoreFactory = { _ in artifacts }
            app.transferLedgerFactory = { _ in SuccessfulTransferLedger() }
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
                        metadata: [UInt8]? = nil, metadataSignature: [UInt8]? = nil, base64: Bool = false,
                        quotedPrintableMetadata: String? = nil) {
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
        if let quotedPrintableMetadata {
            buffer.writeString("--signature-test\r\nContent-Disposition: form-data; name=\"metadata\"\r\n")
            buffer.writeString("Content-Transfer-Encoding: quoted-printable\r\n\r\n\(quotedPrintableMetadata)\r\n")
        }
        if let metadataSignature { part("metadata-signature", metadataSignature, encoded: base64) }
        buffer.writeString("--signature-test--\r\n")
        req.body = buffer
    }

    func testDatabaseTokenAndSignatureAuthorizationAreIndependent() async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let databaseURL = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Postgres integration tests are not enabled")
        }
        try await withApp { app, store, artifacts, chain, _ in
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: databaseURL)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            do {
                try await app.autoRevert()
                try await app.autoMigrate()
                let org = try Organization(name: "Acme", slug: "acme")
                org.id = Self.org
                try await org.create(on: app.db)
                try await OrganizationSubscription(organizationID: org.requireID(), tier: .pro, customerKey: UUID().uuidString,
                    currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
                let hasher = MirrorRouteTests.testHasher()
                let token = try Token(organizationID: Self.org, name: "ci", tokenHash: hasher.hash("test"), scopes: [.write])
                try await token.create(on: app.db)
                app.publishAuthenticatorFactory = { req in PublishTokenAuthenticator(db: req.db, hasher: hasher, envToken: nil) }
                let signature = try chain.sign(Self.archive)
                for bearer in [nil, "invalid"] as [String?] {
                    try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                        self.encode(&req, format: "cms-1.0.0", signature: signature)
                        req.headers.remove(name: .authorization)
                        if let bearer { req.headers.bearerAuthorization = .init(token: bearer) }
                    }) { res async in XCTAssertEqual(res.status, .unauthorized) }
                }
                let readOnly = try Token(organizationID: Self.org, name: "read-only", tokenHash: hasher.hash("read-only"), scopes: [.read])
                try await readOnly.create(on: app.db)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature)
                    req.headers.bearerAuthorization = .init(token: "read-only")
                }) { res async in
                    XCTAssertEqual(res.status, .forbidden)
                    XCTAssertTrue(res.body.string.contains(TokenScope.packagePublish.rawValue))
                }
                let readOnlyPuts = await artifacts.putCount
                let readOnlyPublishes = await store.count
                XCTAssertEqual(readOnlyPuts, 0)
                XCTAssertEqual(readOnlyPublishes, 0)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: try chain.sign([1, 2, 3]))
                }) { res async in XCTAssertEqual(res.status, .unprocessableEntity) }
                await store.setPolicy(.init(requireSignature: true, allowedSigners: [String(repeating: "a", count: 64)], enforcement: .reject))
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature)
                }) { res async in XCTAssertEqual(res.status, .forbidden) }
                await store.setPolicy(nil)
                let deniedPuts = await artifacts.putCount
                let deniedPublishes = await store.count
                XCTAssertEqual(deniedPuts, 0)
                XCTAssertEqual(deniedPublishes, 0)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature)
                }) { res async in XCTAssertEqual(res.status, .created) }
                let accepted = await store.count
                XCTAssertEqual(accepted, 1)
            } catch {
                try? await app.autoRevert()
                throw error
            }
            try await app.autoRevert()
        }
    }

    func testPolicyRejectBeforeArtifactPutAndAudit() async throws {
        try await withApp { app, store, artifacts, chain, audit in
            await store.setPolicy(.init(requireSignature: true, allowedSigners: [], enforcement: .reject))
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.encode(&$0) }) { res async in
                XCTAssertEqual(res.status, .forbidden)
                XCTAssertTrue(res.body.string.contains(SigningPolicyReason.unsigned.detail))
            }
            await store.setPolicy(.init(requireSignature: false, allowedSigners: [String(repeating: "a", count: 64)], enforcement: .reject))
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive))
            }) { res async in XCTAssertEqual(res.status, .forbidden) }
            let puts = await artifacts.putCount
            let published = await store.count
            XCTAssertEqual(puts, 0)
            XCTAssertEqual(published, 0)
            let rejections = await audit.records.filter { $0.action == "publish.signing_policy.rejected" }
            XCTAssertEqual(rejections.count, 2)
            XCTAssertTrue(rejections.allSatisfy { $0.outcome == .denied })
            XCTAssertEqual(try XCTUnwrap(rejections.first).detail, "reason=unsigned")
            XCTAssertEqual(try XCTUnwrap(rejections.dropFirst().first).detail, "reason=signerNotAllowed;signer=\(chain.signer.fingerprint)")
            XCTAssertTrue(rejections.allSatisfy { $0.subject == "acme/tool@1.0.0" })
        }
    }

    func testPolicyWarnAndAllowedSignerPublish() async throws {
        try await withApp { app, store, _, chain, audit in
            await store.setPolicy(.init(requireSignature: true, allowedSigners: [], enforcement: .warn))
            // 경로의 대소문자 변형은 감사 주체를 가르지 않는다(저장소의 발행 감사와 같은 정규형).
            try await app.test(.PUT, "ACME/Tool/1.0.0", beforeRequest: { self.encode(&$0) }) { res async in XCTAssertEqual(res.status, .created) }
            await store.setPolicy(.init(requireSignature: false, allowedSigners: [String(repeating: "a", count: 64)], enforcement: .warn))
            try await app.test(.PUT, "acme/tool/2.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive))
            }) { res async in XCTAssertEqual(res.status, .created) }
            await store.setPolicy(.init(requireSignature: true, allowedSigners: [chain.signer.publicKeyFingerprint], enforcement: .reject))
            try await app.test(.PUT, "acme/tool/3.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive))
            }) { res async in XCTAssertEqual(res.status, .created) }
            let records = await audit.records
            // The route must not duplicate the store-owned transactional warning audit.
            XCTAssertTrue(records.isEmpty)
            let count = await store.count
            XCTAssertEqual(count, 3)
        }
    }

    func testFinalPolicyRejectAuditSurvivesFailedPublish() async throws {
        try await withApp { app, store, artifacts, _, audit in
            await store.setPolicy(nil, afterPreflight: .init(requireSignature: true, allowedSigners: [], enforcement: .reject))
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.encode(&$0) }) { res async in XCTAssertEqual(res.status, .forbidden) }
            let puts = await artifacts.putCount
            let published = await store.count
            XCTAssertEqual(puts, 1)
            XCTAssertEqual(published, 0)
            let records = await audit.records
            XCTAssertTrue(records.contains { $0.action == "publish.signing_policy.rejected" && $0.detail == "reason=unsigned" && $0.outcome == .denied })
        }
    }

    func testWarningUsesFinalPolicyOnly() async throws {
        try await withApp { app, store, _, _, audit in
            await store.setPolicy(.init(requireSignature: true, allowedSigners: [], enforcement: .warn),
                                  afterPreflight: .init(requireSignature: false, allowedSigners: [], enforcement: .reject))
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.encode(&$0) }) { res async in XCTAssertEqual(res.status, .created) }
            let records = await audit.records
            XCTAssertTrue(records.isEmpty)
        }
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
            XCTAssertEqual(input.metadata?.rawJSON, String(bytes: metadata, encoding: .utf8))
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
                    sourceArchive: .init(sha256Hex: input.checksum, byteSize: Int64(input.byteSize)), sourceArchiveStorageKey: input.storageKey, manifests: [], signing: signing, metadata: try XCTUnwrap(input.metadata))])])
            app.packageQueryFactory = { _ in query }
            try await app.test(.GET, "acme/tool/1.0.0") { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as! [String: Any]
                XCTAssertTrue(res.body.string.contains("\"metadata\":" + String(decoding: metadata, as: UTF8.self)))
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
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "public, no-cache, must-revalidate")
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
                ("cms-1.0.0", Array(repeating: 0, count: PublishController.maxSignatureBytes + 1), nil, nil, .payloadTooLarge),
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

    /// 서명이 quoted-printable 로 와도(바이트마다 `=XX`) 디코드한 크기가 상한 안이면 받는다.
    func testQuotedPrintableSignatureWithinDecodedLimit() async throws {
        try await withApp { app, store, _, chain, _ in
            let signature = try chain.sign(Self.archive)
            let encoded = signature.map { String(format: "=%02X", $0) }.joined()
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "test")
                req.headers.contentType = .init(type: "multipart", subType: "form-data", parameters: ["boundary": "qp"])
                req.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: "cms-1.0.0")
                var buffer = ByteBuffer()
                buffer.writeString("--qp\r\nContent-Disposition: form-data; name=\"source-archive\"\r\n\r\n")
                buffer.writeBytes(Self.archive)
                buffer.writeString("\r\n--qp\r\nContent-Disposition: form-data; name=\"source-archive-signature\"\r\n")
                buffer.writeString("Content-Transfer-Encoding: quoted-printable\r\n\r\n\(encoded)\r\n--qp--\r\n")
                req.body = buffer
            }) { res async in XCTAssertEqual(res.status, .created) }
            let stored = await store.last
            XCTAssertEqual(stored?.signature.map { Array($0.archive) }, signature)
            // 경계: 디코드하면 6 KiB(상한 안)인 서명은 인코딩된 크기가 18 KiB 여도 크기로 거부하지 않는다 — 내용이
            // 유효한 CMS 가 아니므로 422 다(413 이 아니다). 디코드한 크기가 상한을 넘으면 413.
            for (count, expected) in [(6144, HTTPResponseStatus.unprocessableEntity), (PublishController.maxSignatureBytes + 1, .payloadTooLarge)] {
                let body = String(repeating: "=00", count: count)
                try await app.test(.PUT, "acme/tool/2.0.0", beforeRequest: { req in
                    req.headers.bearerAuthorization = .init(token: "test")
                    req.headers.contentType = .init(type: "multipart", subType: "form-data", parameters: ["boundary": "qp"])
                    req.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: "cms-1.0.0")
                    var buffer = ByteBuffer()
                    buffer.writeString("--qp\r\nContent-Disposition: form-data; name=\"source-archive\"\r\n\r\n")
                    buffer.writeBytes(Self.archive)
                    buffer.writeString("\r\n--qp\r\nContent-Disposition: form-data; name=\"source-archive-signature\"\r\n")
                    buffer.writeString("Content-Transfer-Encoding: quoted-printable\r\n\r\n\(body)\r\n--qp--\r\n")
                    req.body = buffer
                }) { res async in XCTAssertEqual(res.status, expected, "decoded \(count) bytes") }
            }
        }
    }

    /// quoted-printable 은 메타데이터·서명 파트에서만 받는다. 아카이브는 계약대로 422.
    func testQuotedPrintableArchiveIsRejected() async throws {
        try await withApp { app, store, _, _, _ in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "test")
                req.headers.contentType = .init(type: "multipart", subType: "form-data", parameters: ["boundary": "qp"])
                var buffer = ByteBuffer()
                buffer.writeString("--qp\r\nContent-Disposition: form-data; name=\"source-archive\"\r\n")
                buffer.writeString("Content-Transfer-Encoding: quoted-printable\r\n\r\n=50=4B\r\n--qp--\r\n")
                req.body = buffer
            }) { res async in XCTAssertEqual(res.status, .unprocessableEntity) }
            let count = await store.count
            XCTAssertEqual(count, 0)
        }
    }

    /// 상한의 서명을 base64 로 실은 헤더와 가장 긴 파일 이름의 `Content-Disposition` 이 HTTP/2 헤더 목록의 기본 한도
    /// (16 KiB) 안에 든다 — 그 밖의 헤더(ETag·Digest·Cache-Control·Link 등)의 여유 3 KiB.
    func testSignatureAndFilenameFitTheHeaderBudget() {
        let signature = "X-Swift-Package-Signature".utf8.count + (PublishController.maxSignatureBytes + 2) / 3 * 4
        // 파일 이름: scope(39) + 이름(100) + 버전 + 구분자·확장자. HTTP/2 는 헤더마다 32바이트를 더 센다.
        let filename = "Content-Disposition: attachment; filename=\"\"".utf8.count + 39 + 100 + PublishController.maxVersionLength + 16
        XCTAssertLessThanOrEqual(signature + filename + 2 * 32 + 3072, 16384)
    }

    /// 상한을 넘는 버전 문자열은 서명 여부와 무관하게 받지 않는다(400).
    func testOverlongVersionIsRejected() async throws {
        try await withApp { app, store, _, _, _ in
            let version = "1.0.0-" + String(repeating: "a", count: PublishController.maxVersionLength)
            try await app.test(.PUT, "acme/tool/\(version)", beforeRequest: { self.encode(&$0) }) { res async in
                XCTAssertEqual(res.status, .badRequest)
            }
            let count = await store.count
            XCTAssertEqual(count, 0)
        }
    }

    func testCollectedBodyLimitDoesNotOverflow() {
        XCTAssertEqual(PublishController.collectedBodyLimit(maxArchiveBytes: 100), 100 + PublishController.multipartOverheadAllowance)
        XCTAssertEqual(PublishController.collectedBodyLimit(maxArchiveBytes: Int.max), Int.max)
        XCTAssertEqual(PublishController.collectedBodyLimit(maxArchiveBytes: Int.max - 1), Int.max)
    }

    func testQuotedPrintableDecoding() {
        XCTAssertEqual(PublishController.decodeQuotedPrintable(Array("a=3Db=\r\nc=\nd=7b".utf8)), Array("a=bcd{".utf8))
        XCTAssertEqual(PublishController.decodeQuotedPrintable(Array("plain".utf8)), Array("plain".utf8))
        // 형식이 틀리면(16진수가 아님, 끝에서 잘림) 거부한다.
        XCTAssertNil(PublishController.decodeQuotedPrintable(Array("a=ZZ".utf8)))
        XCTAssertNil(PublishController.decodeQuotedPrintable(Array("a=3".utf8)))
    }

    /// 메타데이터가 quoted-printable 로 와도(레지스트리 명세의 예시) 디코드한 바이트에 대해 서명을 검증한다.
    func testQuotedPrintableMetadataSignature() async throws {
        try await withApp { app, store, _, chain, _ in
            let metadata = Array(#"{"description":"a=b"}"#.utf8)
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive),
                            metadataSignature: try chain.sign(metadata), quotedPrintableMetadata: #"{"description":"a=3Db"}"#)
            }) { res async in XCTAssertEqual(res.status, .created) }
            let stored = await store.last
            XCTAssertNotNil(stored?.signature?.metadata)
            XCTAssertEqual(stored?.metadata?.rawJSON, String(decoding: metadata, as: UTF8.self))
        }
    }

    /// 두 서명의 서명자가 다르면 거부한다 — 저장하는 서명자 정보는 하나다.
    func testMetadataSignatureMustShareTheArchiveSigner() async throws {
        let other = try PackageSignatureTestCertificates()
        try await withApp(extraRoots: [other.root]) { app, store, _, chain, audit in
            let metadata = Array("{}".utf8)
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive), metadata: metadata,
                            metadataSignature: try other.sign(metadata))
            }) { res async in XCTAssertEqual(res.status, .unprocessableEntity) }
            // 같은 키로 다시 발급받은 **다른 인증서**도 거부한다 — 저장하는 지문·subject 는 아카이브 쪽 인증서의 것이다.
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive), metadata: metadata,
                            metadataSignature: try chain.signWithReissuedCertificate(metadata))
            }) { res async in XCTAssertEqual(res.status, .unprocessableEntity) }
            let count = await store.count
            XCTAssertEqual(count, 0)
            let records = await audit.records
            XCTAssertTrue(records.contains { $0.detail?.contains("signature=signerMismatch") == true })
        }
    }
    func testSignedArchiveRequiresMetadataSignatureBeforeStorage() async throws {
        try await withApp { app, store, artifacts, chain, _ in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encode(&req, format: "cms-1.0.0", signature: try chain.sign(Self.archive), metadata: Array("{}".utf8))
            }) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
                XCTAssertTrue(res.body.string.contains("metadata-signature"))
            }
            let count = await store.count
            let puts = await artifacts.putCount
            XCTAssertEqual(count, 0)
            XCTAssertEqual(puts, 0)
        }
    }

    func testSignedAndUnsignedArchivesAcceptAppropriateMetadataSignatures() async throws {
        for signed in [true, false] {
            try await withApp { app, store, _, chain, _ in
                let metadata = Array(#"{"description":"metadata"}"#.utf8)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: signed ? "cms-1.0.0" : nil,
                                signature: signed ? try chain.sign(Self.archive) : nil, metadata: metadata,
                                metadataSignature: signed ? try chain.sign(metadata) : nil)
                }) { res async in XCTAssertEqual(res.status, .created, res.body.string) }
                let stored = await store.last
                XCTAssertEqual(stored?.metadata?.rawJSON, String(decoding: metadata, as: UTF8.self))
                XCTAssertEqual(stored?.signature?.metadata != nil, signed)
            }
        }
    }

    func testDatabaseApprovalDecisionControlsRealCMSSignedPublish() async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let databaseURL = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Disposable PostgreSQL integration is not enabled")
        }
        try await withApp { app, _, artifacts, chain, _ in
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: databaseURL)), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            do {
                let org = try Organization(name: "Approval", slug: "acme"); org.id = Self.org
                try await org.create(on: app.db)
                try await OrganizationSubscription(organizationID: org.requireID(), tier: .pro, customerKey: UUID().uuidString,
                    currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
                let owner = User(email: "approval-owner@example.invalid", name: "owner")
                try await owner.create(on: app.db)
                let ownerID = try owner.requireID()
                try await Membership(userID: ownerID, organizationID: Self.org, role: .owner).create(on: app.db)
                let scope = PackageScope(organizationID: Self.org, scope: try Scope("acme"))
                try await scope.create(on: app.db)
                let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"), visibility: .public)
                try await package.create(on: app.db)
                let token = try Token(organizationID: Self.org, userID: ownerID, name: "approval-publisher",
                                      tokenHash: TokenHasher(pepper: "approval-fixture").generate().hash, scopes: [.write])
                try await token.create(on: app.db)
                let tokenID = try token.requireID()
                try await TokenPackageAccess(organizationID: Self.org, scopeID: scope.requireID(), packageID: package.requireID(),
                                             tokenID: tokenID, permission: .publish).create(on: app.db)
                app.publishAuthenticatorFactory = { _ in
                    PublishRouteTests.StubAuthenticator(identity: .init(tokenID: tokenID, userID: ownerID, organizationID: Self.org,
                        actorLabel: "approval-owner@example.invalid", organizationLabel: "acme", scopes: [.write]))
                }
                app.publishStoreFactory = { req in FluentPublishStore(database: req.db) }
                app.signingStoreFactory = { req in FluentSigningStore(database: req.db, validation: .init(now: { PackageSignatureTestCertificates.time })) }
                let actor = AuthenticatedActor(userID: ownerID, email: "approval-owner@example.invalid", name: "owner", memberships: [])
                app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
                configureAuditLog(app, redactor: .init())
                let signing = FluentSigningStore(database: app.db, validation: .init(now: { PackageSignatureTestCertificates.time }))
                _ = try await signing.createTrustRoot(org: Self.org, caller: ownerID, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
                let request = try await signing.createCertificateRequest(org: Self.org, caller: ownerID, input: .init(pem: chain.pemBundle, kind: "publisherSignature"))
                let signature = try chain.sign(Self.archive)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unprocessableEntity, res.body.string)
                    XCTAssertTrue(res.body.string.contains("차단"))
                })
                let beforeApprovalPuts = await artifacts.putCount
                XCTAssertEqual(beforeApprovalPuts, 0)
                try await app.test(.POST, "api/orgs/\(Self.org)/signing/certificate-requests/\(request.id)/decision", beforeRequest: { req in
                    SigningRouteTests.session(&req); try req.content.encode(["decision": "approve"])
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                let metadata = Array(#"{ "extra":{"signed":true},"description":"서명된 원문" }"#.utf8)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature, metadata: metadata)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unprocessableEntity)
                    XCTAssertTrue(res.body.string.contains("metadata-signature"))
                })
                let rejectedReleases = try await Release.query(on: app.db).count()
                let rejectedSignatures = try await ReleaseSignatureRecord.query(on: app.db).count()
                let rejectedPuts = await artifacts.putCount
                XCTAssertEqual(rejectedReleases, 0)
                XCTAssertEqual(rejectedSignatures, 0)
                XCTAssertEqual(rejectedPuts, 0)
                let metadataSignature = try chain.sign(metadata)
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: signature, metadata: metadata, metadataSignature: metadataSignature)
                    req.headers.replaceOrAdd(name: "X-Swift-Registry-Visibility", value: "public")
                }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
                let storedRelease = try await Release.query(on: app.db).first()
                let published = try XCTUnwrap(storedRelease)
                XCTAssertEqual(published.metadataRaw, String(decoding: metadata, as: UTF8.self))
                let persistedSignature = try await ReleaseSignatureRecord.query(on: app.db).first()
                XCTAssertEqual(persistedSignature?.metadataSignature, Data(metadataSignature))
                try await app.test(.GET, "acme/tool/1.0.0") { res async in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertTrue(res.body.string.contains("\"metadata\":" + String(decoding: metadata, as: UTF8.self)))
                }
                let rejectedChain = try PackageSignatureTestCertificates(intermediate: true)
                _ = try await signing.createTrustRoot(org: Self.org, caller: ownerID, input: .init(name: "Other root", pem: rejectedChain.root.pemEncoded, der: nil))
                let rejected = try await signing.createCertificateRequest(org: Self.org, caller: ownerID, input: .init(pem: rejectedChain.pemBundle, kind: "publisherSignature"))
                try await app.test(.POST, "api/orgs/\(Self.org)/signing/certificate-requests/\(rejected.id)/decision", beforeRequest: { req in
                    SigningRouteTests.session(&req); try req.content.encode(["decision": "reject"])
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                try await app.test(.PUT, "acme/tool/1.0.1", beforeRequest: { req in
                    self.encode(&req, format: "cms-1.0.0", signature: try rejectedChain.sign(Self.archive))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unprocessableEntity, res.body.string)
                    XCTAssertTrue(res.body.string.contains("차단"), res.body.string)
                })
                let releases = try await Release.query(on: app.db).count()
                let puts = await artifacts.putCount
                XCTAssertEqual(releases, 1); XCTAssertEqual(puts, 1)
                try await app.test(.PUT, "acme/tool/1.0.2", beforeRequest: { req in
                    self.encode(&req, metadata: metadata)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .created, res.body.string) })
                let unsignedRelease = try await Release.query(on: app.db).filter(\.$version == "1.0.2").first()
                XCTAssertEqual(unsignedRelease?.metadataRaw, String(decoding: metadata, as: UTF8.self))
                let finalReleases = try await Release.query(on: app.db).count()
                let finalSignatures = try await ReleaseSignatureRecord.query(on: app.db).count()
                let finalPuts = await artifacts.putCount
                XCTAssertEqual(finalReleases, 2)
                XCTAssertEqual(finalSignatures, 1)
                XCTAssertEqual(finalPuts, 2)
                let decisions = try await AuditEvent.query(on: app.db).filter(\.$action ~~ ["signing.certificate_request.approved", "signing.certificate_request.rejected"]).all()
                XCTAssertEqual(decisions.count, 2)
            } catch { try? await app.autoRevert(); throw error }
            try await app.autoRevert()
        }
    }

}
