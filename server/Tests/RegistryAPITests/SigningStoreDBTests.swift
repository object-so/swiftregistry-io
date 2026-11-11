import Fluent
import FluentPostgresDriver
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

/// RUN_DB_INTEGRATION_TESTS 로 명시적으로 켠 로컬 테스트 DB 에서만 실행한다.
final class SigningStoreDBTests: XCTestCase {
    private func withDB(_ body: (Application, UUID, UUID, UUID, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert(); try await app.autoMigrate()
            let owner = User(email: "sign-owner@example.com", name: "owner")
            let member = User(email: "sign-member@example.com", name: "member")
            try await owner.create(on: app.db); try await member.create(on: app.db)
            let org = try Organization(name: "signing", slug: "signing")
            let other = try Organization(name: "other", slug: "other")
            try await org.create(on: app.db); try await other.create(on: app.db)
            let orgID = try org.requireID(); let otherID = try other.requireID(); let ownerID = try owner.requireID(); let memberID = try member.requireID()
            try await Membership(userID: ownerID, organizationID: orgID, role: .owner).create(on: app.db)
            try await Membership(userID: memberID, organizationID: orgID, role: .member).create(on: app.db)
            try await Membership(userID: ownerID, organizationID: otherID, role: .owner).create(on: app.db)
            try await body(app, orgID, otherID, ownerID, memberID)
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
        try await app.autoRevert(); try await app.asyncShutdown()
    }

    private enum AuditInsertFailure: Error, Equatable { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testSigningMaterialChangesPersistRequiredAuditEvents() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }), clientIP: "203.0.113.9")
            let root = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "루트", pem: chain.root.pemEncoded, der: nil))
            let first = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.bundled.leafOnly, kind: "publisherSignature")).response
            _ = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.bundled.withIntermediate, kind: "publisherSignature"))
            for status in ["blocked", "active", "revoked"] {
                _ = try await store.updateCertificate(org: org, caller: owner, id: first.id, status: status)
            }
            _ = try await store.deleteTrustRoot(org: org, caller: owner, id: root.id)
            let events = try await AuditEvent.query(on: app.db).sort(\.$createdAt).all()
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
            XCTAssertEqual(events.map(\.action), ["signing.trust_root.created", "signing.certificate.created", "signing.certificate.bundle_replaced",
                                                   "signing.certificate.status_changed", "signing.certificate.status_changed", "signing.certificate.revoked", "signing.trust_root.deleted"])
            XCTAssertEqual(events.map(\.subject), [root.fingerprint, first.fingerprint, first.fingerprint, first.fingerprint, first.fingerprint, first.fingerprint, root.fingerprint])
            XCTAssertEqual(events.map(\.detail), ["루트", nil, nil, "blocked", "active", "owner revocation", "루트"])
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "signing")
                XCTAssertEqual(event.$actor.id, owner)
                XCTAssertEqual(event.actorLabel, "sign-owner@example.com")
                XCTAssertEqual(event.ip, "203.0.113.9")
                XCTAssertNotNil(event.createdAt)
                XCTAssertFalse(event.detail?.contains("BEGIN CERTIFICATE") == true)
            }
        }
    }

    func testSigningMaterialChangesRollBackWhenAuditInsertFails() async throws {
        for operation in ["certificate-create", "bundle-replace", "status", "root-create", "root-delete"] {
            try await withDB { app, org, _, owner, _ in
                let chain = try SigningTestCertificates.chain()
                let initial = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
                var certificateID: UUID?
                var rootID: UUID?
                if operation == "bundle-replace" {
                    certificateID = try await initial.createCertificate(org: org, caller: owner, input: .init(pem: chain.bundled.leafOnly, kind: "publisherSignature")).response.id
                }
                if operation == "status" {
                    certificateID = try await initial.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature")).response.id
                    _ = try await initial.createCertificate(org: org, caller: owner, input: .init(pem: chain.second, kind: "publisherSignature"))
                }
                if operation == "root-delete" {
                    rootID = try await initial.createTrustRoot(org: org, caller: owner, input: .init(name: "루트", pem: chain.root.pemEncoded, der: nil)).id
                }
                let beforeCertificates = try await SigningCertificateRecord.query(on: app.db).all()
                let beforeRoots = try await SigningTrustRootRecord.query(on: app.db).all()
                let beforeEvents = try await AuditEvent.query(on: app.db).all().map { try $0.requireID() }
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
                do {
                    switch operation {
                    case "certificate-create":
                        _ = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
                    case "bundle-replace":
                        _ = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.bundled.withIntermediate, kind: "publisherSignature"))
                    case "status":
                        _ = try await store.updateCertificate(org: org, caller: owner, id: XCTUnwrap(certificateID), status: "revoked")
                    case "root-create":
                        _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "루트", pem: chain.root.pemEncoded, der: nil))
                    default:
                        _ = try await store.deleteTrustRoot(org: org, caller: owner, id: XCTUnwrap(rootID))
                    }
                    XCTFail("Signing material mutation must fail when audit insertion fails: \(operation)")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let certificates = try await SigningCertificateRecord.query(on: app.db).all()
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: certificates.map { ($0.id, $0.pem) }), Dictionary(uniqueKeysWithValues: beforeCertificates.map { ($0.id, $0.pem) }))
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: certificates.map { ($0.id, $0.status) }), Dictionary(uniqueKeysWithValues: beforeCertificates.map { ($0.id, $0.status) }))
                let roots = try await SigningTrustRootRecord.query(on: app.db).all()
                XCTAssertEqual(Set(roots.compactMap(\.id)), Set(beforeRoots.compactMap(\.id)))
                let events = try await AuditEvent.query(on: app.db).all().map { try $0.requireID() }
                XCTAssertEqual(Set(events), Set(beforeEvents))
            }
        }
    }

    func testMigrationsUniquenessAndTenantBoundaries() async throws {
        try await withDB { app, org, other, owner, member in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let input = SigningCertificateInput(pem: chain.first, kind: "publisherSignature")
            let first = try await store.createCertificate(org: org, caller: owner, input: input).response
            let listed = try await store.certificates(org: org, caller: member, id: nil)
            XCTAssertEqual(listed.map(\.id), [first.id])
            await XCTAssertThrowsErrorAsync(try await store.createCertificate(org: org, caller: owner, input: input)) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            // 지문 유일성은 조직 단위다.
            _ = try await store.createCertificate(org: other, caller: owner, input: input)
            await XCTAssertThrowsErrorAsync(try await store.createCertificate(org: org, caller: member, input: input)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.certificates(org: other, caller: owner, id: first.id)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.updateCertificate(org: other, caller: owner, id: first.id, status: "revoked")) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            let rootInput = SigningTrustRootInput(name: "루트", pem: nil, der: Data(chain.root.derEncoded).base64EncodedString())
            let root = try await store.createTrustRoot(org: org, caller: owner, input: rootInput)
            XCTAssertEqual(Data(base64Encoded: root.der), Data(chain.root.derEncoded))
            let roots = try await store.trustRoots(org: org, caller: member, id: root.id)
            XCTAssertEqual(roots.map(\.id), [root.id])
            await XCTAssertThrowsErrorAsync(try await store.createTrustRoot(org: org, caller: owner,
                input: .init(name: "다른 이름", pem: chain.root.pemEncoded, der: nil))) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let otherChain = try SigningTestCertificates.chain()
            await XCTAssertThrowsErrorAsync(try await store.createTrustRoot(org: org, caller: owner,
                input: .init(name: "루트", pem: otherChain.root.pemEncoded, der: nil))) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            await XCTAssertThrowsErrorAsync(try await store.trustRoots(org: other, caller: owner, id: root.id)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.deleteTrustRoot(org: other, caller: owner, id: root.id)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.deleteTrustRoot(org: org, caller: member, id: root.id)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            let verified = try await store.certificates(org: org, caller: owner, id: first.id)
            XCTAssertEqual(verified.first?.decision, "valid")
            _ = try await store.deleteTrustRoot(org: org, caller: owner, id: root.id)
            let remaining = try await store.trustRoots(org: org, caller: member, id: nil)
            XCTAssertTrue(remaining.isEmpty)
        }
    }

    func testKeyStatusAggregationAndOrganizationIsolation() async throws {
        try await withDB { app, org, other, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let first = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature")).response
            _ = try await store.updateCertificate(org: org, caller: owner, id: first.id, status: "revoked")
            let second = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.second, kind: "registryAttestation")).response
            XCTAssertNotEqual(first.fingerprint, second.fingerprint)
            XCTAssertEqual(first.publicKeyFingerprint, second.publicKeyFingerprint)
            XCTAssertEqual(second.decision, "revoked")
            await XCTAssertThrowsErrorAsync(try await store.updateCertificate(org: org, caller: owner, id: second.id, status: "blocked")) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let values = try await store.certificates(org: org, caller: owner, id: nil)
            XCTAssertEqual(values.map(\.status), ["revoked", "revoked"])
            XCTAssertEqual(values.map(\.decision), ["revoked", "revoked"])
            let revocations = try await SigningCertificateRevocation.query(on: app.db).all()
            XCTAssertEqual(revocations.count, 2)
            let isolated = try await store.createCertificate(org: other, caller: owner, input: .init(pem: chain.second, kind: "publisherSignature")).response
            XCTAssertEqual(isolated.status, "active"); XCTAssertEqual(isolated.decision, "invalidChain")
        }
    }

    func testFingerprintCheckConstraints() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let signer = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature")).response
            let root = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "루트", pem: chain.root.pemEncoded, der: nil))
            let sql = app.db as! any SQLDatabase
            for column in ["fingerprint", "public_key_fingerprint"] {
                for value in [String(repeating: "A", count: 64), String(repeating: "a", count: 63), String(repeating: "g", count: 64)] {
                    await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE signing_certificates SET \(ident: column) = \(bind: value) WHERE id = \(bind: signer.id)").run()) { _ in }
                }
            }
            await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE signing_trust_roots SET fingerprint = \(bind: String(repeating: "A", count: 64)) WHERE id = \(bind: root.id)").run()) { _ in }
        }
    }

    func testPrivateReleaseLookupHidesOtherOrganizationsAndNonMembers() async throws {
        try await withDB { app, org, other, owner, member in
            let scope = PackageScope(organizationID: org, scope: try Scope("signing")); try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("lib"), visibility: .private)
            try await package.create(on: app.db)
            let membership = try await Membership.query(on: app.db).filter(\.$organization.$id == org)
                .filter(\.$user.$id == member).first()
            let membershipID = try XCTUnwrap(membership).requireID()
            try await PackageGrant(organizationID: org, scopeID: scope.requireID(), packageID: package.requireID(),
                                   subject: .member(membershipID), permission: .read).create(on: app.db)
            let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0")); try await release.create(on: app.db)
            let store = FluentSigningStore(database: app.db)
            let result = try await store.releaseSignature(org: org, caller: member, scope: "signing", name: "lib", version: "1.0.0")
            XCTAssertFalse(result.publisherSignature.present); XCTAssertFalse(result.registryAttestation.present)
            await XCTAssertThrowsErrorAsync(try await store.releaseSignature(org: other, caller: owner, scope: "signing", name: "lib", version: "1.0.0")) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.releaseSignature(org: org, caller: UUID(), scope: "signing", name: "lib", version: "1.0.0")) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            // 권한이 먼저다: 멤버가 아니면 좌표가 틀려도 404, 멤버면 422.
            await XCTAssertThrowsErrorAsync(try await store.releaseSignature(org: org, caller: UUID(), scope: "signing", name: "lib", version: "not-a-version")) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.releaseSignature(org: org, caller: member, scope: "signing", name: "lib", version: "not-a-version")) { error in
                XCTAssertEqual(error as? SigningStoreError, .invalidInput)
            }
        }
    }
    func testApprovalRequestSchemaRejectsInvalidOrInconsistentState() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let certificate = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature")).response
            let sql = app.db as! any SQLDatabase
            let requestID = UUID()
            try await sql.raw("""
                INSERT INTO signing_certificate_requests (id, certificate_id, status, created_at)
                VALUES (\(bind: requestID), \(bind: certificate.id), 'pending', now())
                """).run()
            let pending = try await SigningCertificateRequest.find(requestID, on: app.db)
            XCTAssertEqual(pending?.status, .pending)
            XCTAssertNotNil(pending?.createdAt)
            await XCTAssertThrowsErrorAsync(try await sql.raw("""
                INSERT INTO signing_certificate_requests (id, certificate_id, status)
                VALUES (\(bind: UUID()), \(bind: certificate.id), 'pending')
                """).run()) { _ in }
            await XCTAssertThrowsErrorAsync(try await sql.raw("""
                INSERT INTO signing_certificate_requests (id, certificate_id, status)
                VALUES (\(bind: UUID()), \(bind: UUID()), 'pending')
                """).run()) { _ in }
            for status in ["unknown", "approved", "rejected"] {
                await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE signing_certificate_requests SET status = \(bind: status) WHERE id = \(bind: requestID)").run()) { _ in }
            }
            await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE signing_certificate_requests SET decided_at = now() WHERE id = \(bind: requestID)").run()) { _ in }
            try await sql.raw("UPDATE signing_certificate_requests SET status = 'approved', decided_at = now() WHERE id = \(bind: requestID)").run()
            struct State: Decodable { let status: String }
            let row = try await sql.raw("SELECT status FROM signing_certificate_requests WHERE id = \(bind: requestID)").first(decoding: State.self)
            XCTAssertEqual(row?.status, "approved")
            let decided = try await SigningCertificateRequest.find(requestID, on: app.db)
            XCTAssertEqual(decided?.status, .approved)
            XCTAssertNotNil(decided?.decidedAt)
        }
    }

    func testPendingApprovalCannotBeBypassedByCertificateStatusPatch() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            let certificate = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature")).response
            _ = try await store.updateCertificate(org: org, caller: owner, id: certificate.id, status: "blocked")
            try await SigningCertificateRequest(certificateID: certificate.id).create(on: app.db)
            await XCTAssertThrowsErrorAsync(try await store.updateCertificate(org: org, caller: owner, id: certificate.id, status: "active")) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let stored = try await SigningCertificateRecord.find(certificate.id, on: app.db)
            XCTAssertEqual(stored?.status, "blocked")
            let sibling = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.second, kind: "publisherSignature")).response
            await XCTAssertThrowsErrorAsync(try await store.updateCertificate(org: org, caller: owner, id: sibling.id, status: "active")) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let siblings = try await SigningCertificateRecord.query(on: app.db).all()
            XCTAssertEqual(siblings.count, 2)
            XCTAssertTrue(siblings.allSatisfy { $0.status == "blocked" })

        }
    }

    func testCertificateApprovalActivatesKeyAndReplayDoesNotUndoRevocation() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }), clientIP: "203.0.113.9")
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            XCTAssertEqual(request.status, .pending); XCTAssertEqual(request.certificateStatus, "blocked")
            XCTAssertNil(request.decidedAt)
            let pendingCertificate = try await store.certificates(org: org, caller: owner, id: request.certificateID)
            XCTAssertEqual(pendingCertificate.first?.decision, "blocked")
            _ = try await store.createCertificate(org: org, caller: owner, input: .init(pem: chain.second, kind: "publisherSignature"))
            let approved = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)
            XCTAssertEqual(approved.status, .approved); XCTAssertEqual(approved.certificateStatus, "active")
            XCTAssertNotNil(approved.decidedAt)
            let activated = try await SigningCertificateRecord.query(on: app.db).all()
            XCTAssertEqual(activated.count, 2)
            XCTAssertTrue(activated.allSatisfy { $0.status == "active" })

            let approvedCertificate = try await store.certificates(org: org, caller: owner, id: request.certificateID)
            XCTAssertTrue(["valid", "expiringSoon"].contains(approvedCertificate.first?.decision ?? "missing"))
            _ = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)
            let decisions = try await AuditEvent.query(on: app.db).filter(\.$action == "signing.certificate_request.approved").all()
            XCTAssertEqual(decisions.count, 1)
            XCTAssertEqual(decisions.first?.$organization.id, org); XCTAssertEqual(decisions.first?.$actor.id, owner)
            XCTAssertEqual(decisions.first?.subject, request.id.uuidString)
            XCTAssertEqual(decisions.first?.outcome, .success); XCTAssertEqual(decisions.first?.ip, "203.0.113.9")
            _ = try await store.updateCertificate(org: org, caller: owner, id: request.certificateID, status: "revoked")
            let before = try await SigningCertificateRequest.find(request.id, on: app.db)
            let replay = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)
            XCTAssertEqual(replay.certificateStatus, "revoked")
            let after = try await SigningCertificateRequest.find(request.id, on: app.db)
            XCTAssertEqual(after?.decidedAt, before?.decidedAt)
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .rejected)) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
        }
    }

    func testCertificateRejectionKeepsKeyBlockedAndCannotBeReapproved() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            let rejected = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .rejected)
            XCTAssertEqual(rejected.status, .rejected); XCTAssertEqual(rejected.certificateStatus, "blocked")
            _ = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .rejected)
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let decisions = try await AuditEvent.query(on: app.db).filter(\.$action == "signing.certificate_request.rejected").all()
            XCTAssertEqual(decisions.count, 1)
        }
    }

    func testApprovalRequiresCurrentTrustAndDoesNotResurrectRevokedKey() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)) { error in
                XCTAssertEqual(error as? SigningStoreError, .invalidInput)
            }
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            _ = try await store.updateCertificate(org: org, caller: owner, id: request.certificateID, status: "revoked")
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let rejected = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .rejected)
            XCTAssertEqual(rejected.certificateStatus, "revoked")
        }
    }

    func testApprovalRequestMutationsRollBackWhenAuditInsertFails() async throws {
        for operation in ["create", "approve", "reject"] {
            try await withDB { app, org, _, owner, _ in
                let chain = try SigningTestCertificates.chain()
                let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
                _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
                let request = operation == "create" ? nil : try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
                let before = try await AuditEvent.query(on: app.db).count()
                let sql = app.db as! any SQLDatabase
                try await sql.raw("""
                    ALTER TABLE audit_events ADD CONSTRAINT reject_signing_request_fixture
                    CHECK (action NOT LIKE 'signing.certificate_request.%') NOT VALID
                    """).run()
                do {
                    if let request {
                        _ = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: operation == "approve" ? .approved : .rejected)
                    } else {
                        _ = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
                    }
                    XCTFail("Audit failure must roll back the entire approval operation")
                } catch {
                    XCTAssertTrue(String(reflecting: error).contains("reject_signing_request_fixture"))
                }
                let requests = try await SigningCertificateRequest.query(on: app.db).all()
                let certificates = try await SigningCertificateRecord.query(on: app.db).all()
                let audits = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(audits, before)
                XCTAssertEqual(requests.count, request == nil ? 0 : 1)
                XCTAssertEqual(certificates.count, request == nil ? 0 : 1)
                if request != nil {
                    XCTAssertEqual(requests.first?.status, .pending); XCTAssertNil(requests.first?.decidedAt)
                    XCTAssertEqual(certificates.first?.status, "blocked")
                }
            }
        }
    }

    func testApprovalRequestRequiresOwnerAndHidesOtherTenant() async throws {
        try await withDB { app, org, other, owner, member in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            await XCTAssertThrowsErrorAsync(try await store.createCertificateRequest(org: org, caller: member, input: .init(pem: "invalid", kind: "invalid"))) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            await XCTAssertThrowsErrorAsync(try await store.certificateRequests(org: org, caller: member, id: nil)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: other, caller: owner, id: request.id, decision: .approved)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.second, kind: "publisherSignature"))) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let all = try await store.certificateRequests(org: org, caller: owner, id: nil)
            XCTAssertEqual(all.map(\.id), [request.id])
        }
    }

    func testApprovalRequestRejectsPrivateKeyInputAndKeepsCertificateLimit() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            for pem in [chain.first + "\n-----BEGIN PRIVATE KEY-----\nAA==\n-----END PRIVATE KEY-----", String(repeating: "x", count: SigningValidation.maxCertificateBytes + 1)] {
                await XCTAssertThrowsErrorAsync(try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: pem, kind: "publisherSignature"))) { error in
                    XCTAssertEqual(error as? SigningStoreError, .invalidInput)
                }
            }
            var validation = SigningValidation(now: { SigningTestCertificates.time })
            validation.maxCertificatesPerOrganization = 0
            let limited = FluentSigningStore(database: app.db, validation: validation)
            await XCTAssertThrowsErrorAsync(try await limited.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))) { error in
                XCTAssertEqual(error as? SigningStoreError, .limitExceeded)
            }
            let certificates = try await SigningCertificateRecord.query(on: app.db).count()
            let requests = try await SigningCertificateRequest.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(certificates, 0); XCTAssertEqual(requests, 0); XCTAssertEqual(audits, 0)
        }
    }

    func testApprovalHTTPCreateGetAndDecisionUseRequiredAuditAndCSRF() async throws {
        try await withDB { app, org, _, owner, _ in
            RegistryRouting.installProblemRenderer(app)
            app.tokenHasher = MirrorRouteTests.testHasher()
            let actor = AuthenticatedActor(userID: owner, email: "sign-owner@example.com", name: "owner", memberships: [])
            app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
            app.signingStoreFactory = { req in FluentSigningStore(database: req.db, validation: .init(now: { SigningTestCertificates.time })) }
            try app.register(collection: SigningController())
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            let path = "api/orgs/\(org)/signing/certificate-requests"
            var created: SigningCertificateRequestResponse?
            try await app.test(.POST, path, beforeRequest: { req in
                SigningRouteTests.session(&req); try req.content.encode(SigningCertificateInput(pem: chain.first, kind: "publisherSignature"))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .created)
                XCTAssertEqual(res.headers[.cacheControl].first, "private, no-store")
                if res.status == .created { created = try res.content.decode(SigningCertificateRequestResponse.self) }
            })
            guard let request = created else { XCTFail("Creation must return a request"); return }
            try await app.test(.GET, path + "/\(request.id)", beforeRequest: SigningRouteTests.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode(SigningCertificateRequestResponse.self).status, .pending)
            })
            try await app.test(.POST, path + "/\(request.id)/decision", beforeRequest: { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
                try req.content.encode(["decision": "approve"])
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            try await app.test(.POST, path + "/\(request.id)/decision", beforeRequest: { req in
                SigningRouteTests.session(&req); try req.content.encode(["decision": "approve"])
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode(SigningCertificateRequestResponse.self).status, .approved)
            })
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "signing.certificate_request.approved").all()
            XCTAssertEqual(audits.count, 1)
        }
    }

    private func installApprovalHTTP(_ app: Application, caller: UUID?) throws {
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = MirrorRouteTests.testHasher()
        let actor = caller.map { AuthenticatedActor(userID: $0, email: "fixture@example.invalid", name: "fixture", memberships: []) }
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
        app.signingStoreFactory = { req in FluentSigningStore(database: req.db, validation: .init(now: { SigningTestCertificates.time })) }
        try app.register(collection: SigningController())
    }

    func testApprovalHTTPRequiresSessionAndOwnerBeforeBodyParsing() async throws {
        try await withDB { app, org, _, _, member in
            try self.installApprovalHTTP(app, caller: member)
            let path = "api/orgs/\(org)/signing/certificate-requests"
            try await app.test(.GET, path, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            for body in ["invalid", String(repeating: "x", count: 140000)] {
                try await app.test(.POST, path, beforeRequest: { req in
                    SigningRouteTests.session(&req); req.body.writeString(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            }
            try await app.test(.GET, path, beforeRequest: SigningRouteTests.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .notFound)
            })
            let count = try await SigningCertificateRequest.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testApprovalHTTPDecisionErrorsPreservePendingAndHideOtherTenant() async throws {
        try await withDB { app, org, other, owner, _ in
            try self.installApprovalHTTP(app, caller: owner)
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            let path = "api/orgs/\(org)/signing/certificate-requests/\(request.id)/decision"
            for (body, status) in [("invalid", HTTPResponseStatus.badRequest), ("{}", .badRequest), ("{\"decision\":\"pending\"}", .unprocessableEntity), (String(repeating: "x", count: 2048), .payloadTooLarge)] {
                try await app.test(.POST, path, beforeRequest: { req in
                    SigningRouteTests.session(&req); req.body.writeString(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, status) })
            }
            try await app.test(.POST, path, beforeRequest: { req in
                SigningRouteTests.session(&req); req.headers.contentType = .plainText
                req.body.writeString("{\"decision\":\"approve\"}")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
            let crossTenant = "api/orgs/\(other)/signing/certificate-requests/\(request.id)/decision"
            try await app.test(.POST, crossTenant, beforeRequest: { req in
                SigningRouteTests.session(&req); req.body.writeString("invalid")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            let saved = try await SigningCertificateRequest.find(request.id, on: app.db)
            XCTAssertEqual(saved?.status, .pending); XCTAssertNil(saved?.decidedAt)
        }
    }

    func testApprovalHTTPAuditFailureIsGenericAndRollsBackDecision() async throws {
        try await withDB { app, org, _, owner, _ in
            try self.installApprovalHTTP(app, caller: owner)
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            let before = try await AuditEvent.query(on: app.db).count()
            let sql = app.db as! any SQLDatabase
            try await sql.raw("ALTER TABLE audit_events ADD CONSTRAINT reject_signing_http_fixture CHECK (action <> 'signing.certificate_request.approved') NOT VALID").run()
            try await app.test(.POST, "api/orgs/\(org)/signing/certificate-requests/\(request.id)/decision", beforeRequest: { req in
                SigningRouteTests.session(&req); try req.content.encode(["decision": "approve"])
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertFalse(res.body.string.contains("reject_signing_http_fixture"))
                XCTAssertFalse(res.body.string.contains("swr_valid"))
            })
            let saved = try await SigningCertificateRequest.find(request.id, on: app.db)
            let certificate = try await SigningCertificateRecord.find(request.certificateID, on: app.db)
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(saved?.status, .pending); XCTAssertEqual(certificate?.status, "blocked")
            XCTAssertEqual(audits, before)
        }
    }

    func testConcurrentApprovalAndRejectionCommitExactlyOneDecision() async throws {
        try await withDB { app, org, _, owner, _ in
            let chain = try SigningTestCertificates.chain()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
            let request = try await store.createCertificateRequest(org: org, caller: owner, input: .init(pem: chain.first, kind: "publisherSignature"))
            func decide(_ decision: SigningApprovalStatus) async -> String {
                do {
                    _ = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: decision)
                    return "ok:" + decision.rawValue
                } catch SigningStoreError.conflict { return "conflict" }
                catch { return "unexpected:" + String(describing: error) }
            }
            async let approval = decide(.approved)
            async let rejection = decide(.rejected)
            let results = await [approval, rejection].sorted()
            XCTAssertTrue(results == ["conflict", "ok:approved"] || results == ["conflict", "ok:rejected"], "Only one decision may commit: \(results)")
            let saved = try await SigningCertificateRequest.find(request.id, on: app.db)
            let certificate = try await SigningCertificateRecord.find(request.certificateID, on: app.db)
            XCTAssertEqual(certificate?.status, saved?.status == .approved ? "active" : "blocked")
            let decisions = try await AuditEvent.query(on: app.db).filter(\.$action ~~ ["signing.certificate_request.approved", "signing.certificate_request.rejected"]).all()
            XCTAssertEqual(decisions.count, 1)
        }
    }


    func testApprovalHTTPLogsResponsesAndCompleteAuditRowsDoNotDiscloseSecrets() async throws {
        for decision in ["approve", "reject"] {
            try await withDB { app, org, _, owner, _ in
                let probe = AuditHTTPSecretProbe(); probe.install(app)
                let ownerRow = try await User.find(owner, on: app.db)
                let actor = try XCTUnwrap(ownerRow); actor.email = AuditHTTPSecretProbe.markedEmail
                try await actor.update(on: app.db)
                try self.installApprovalHTTP(app, caller: owner)
                let chain = try SigningTestCertificates.chain()
                let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
                _ = try await store.createTrustRoot(org: org, caller: owner, input: .init(name: "Root", pem: chain.root.pemEncoded, der: nil))
                let path = "api/orgs/\(org)/signing/certificate-requests"
                var created: SigningCertificateRequestResponse?
                try await app.test(.POST, path + AuditHTTPSecretProbe.query, beforeRequest: { req in
                    AuditHTTPSecretProbe.session(&req)
                    try req.content.encode(SigningCertificateInput(pem: chain.first, kind: "publisherSignature"))
                }, afterResponse: { res async throws in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .created)
                    if res.status == .created { created = try res.content.decode(SigningCertificateRequestResponse.self) }
                })
                let request = try XCTUnwrap(created)
                try await app.test(.GET, path + "/\(request.id)" + AuditHTTPSecretProbe.query, beforeRequest: AuditHTTPSecretProbe.session, afterResponse: { res async in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .ok)
                })
                try await app.test(.POST, path + "/\(request.id)/decision" + AuditHTTPSecretProbe.query, beforeRequest: { req in
                    req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
                    try req.content.encode(["decision": decision])
                }, afterResponse: { res async in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .forbidden)
                })
                try await app.test(.POST, path + "/\(request.id)/decision" + AuditHTTPSecretProbe.query, beforeRequest: { req in
                    AuditHTTPSecretProbe.session(&req); try req.content.encode(["decision": decision])
                }, afterResponse: { res async throws in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(try res.content.decode(SigningCertificateRequestResponse.self).status, decision == "approve" ? .approved : .rejected)
                })
                try await app.test(.POST, path + AuditHTTPSecretProbe.query, beforeRequest: { req in
                    AuditHTTPSecretProbe.session(&req)
                    try req.content.encode(SigningCertificateInput(pem: "-----BEGIN PRIVATE KEY-----\nopaque-private-canary\n-----END PRIVATE KEY-----", kind: "publisherSignature"))
                }, afterResponse: { res async in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .unprocessableEntity)
                })
                try await app.test(.GET, path + AuditHTTPSecretProbe.query, beforeRequest: AuditHTTPSecretProbe.session, afterResponse: { res async in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .ok)
                })
                let audits = try await probe.verify(on: app.db, requestCount: 6, auditCount: 3)
                XCTAssertTrue(audits.contains(owner.uuidString.lowercased()))
                XCTAssertTrue(audits.contains(request.publicKeyFingerprint))
            }
        }
    }
}

extension SigningStoreDBTests {
    func testPackageVisibilityAuthorizationQuotaConfirmationAndAudit() async throws {
        try await withDB { app, org, _, owner, member in
            try self.installApprovalHTTP(app, caller: owner)
            try app.register(collection: PackageSigningDashboardController())
            let scope = try PackageScope(organizationID: org, scope: Scope("signing"))
            try await scope.create(on: app.db)
            let package = try Package(scopeID: scope.requireID(), name: PackageName("kit"), visibility: .public)
            try await package.create(on: app.db)
            let path = "api/orgs/\(org)/packages/signing/kit/visibility"
            try await app.test(.PATCH, path, beforeRequest: { req in
                SigningRouteTests.session(&req)
                try req.content.encode(PackageVisibilityInput(visibility: .private, confirmName: "signing.wrong"))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unprocessableEntity)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                XCTAssertEqual(problem.status, 422)
            })
            try await app.test(.PATCH, path, beforeRequest: { req in
                SigningRouteTests.session(&req)
                try req.content.encode(PackageVisibilityInput(visibility: .private, confirmName: "signing.kit"))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .forbidden)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                XCTAssertEqual(problem.detail, "요금제 한도")
            })
            let store = FluentSigningStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.changeVisibility(org: org, caller: member, scope: "signing", name: "kit",
                input: .init(visibility: .public, confirmName: "signing.kit"))) { error in XCTAssertEqual(error as? SigningStoreError, .notFound) }
            // 공개 전환은 Free에서도 가능하다. DB 초기화로 기존 private 행을 준비한다.
            package.visibility = .private
            try await package.update(on: app.db)
            let changed = try await store.changeVisibility(org: org, caller: owner, scope: "signing", name: "kit",
                input: .init(visibility: .public, confirmName: "signing.kit"))
            XCTAssertEqual(changed.visibility, .public)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "package.visibility.changed").all()
            XCTAssertEqual(audits.count, 1)
            XCTAssertEqual(audits.first?.subject, "signing.kit")
            XCTAssertEqual(audits.first?.detail, "public")
        }
    }

    func testCAUnavailableReturnsProblemJSON() async throws {
        try await withDB { app, org, _, owner, _ in
            try self.installApprovalHTTP(app, caller: owner)
            try app.register(collection: PackageSigningDashboardController())
            app.registryCAProvider = { throw RegistryCA.Failure.unavailable }
            try await app.test(.POST, "api/orgs/\(org)/signing/csr", beforeRequest: { req in
                SigningRouteTests.session(&req)
                try req.content.encode(CSRInput(csrPEM: "invalid"))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .serviceUnavailable)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(buffer: res.body))
                XCTAssertEqual(problem.status, 503)
            })
        }
    }

    func testCAIssuanceSeparateApprovalRevocationDetailAndPublicCRL() async throws {
        try await withDB { app, org, other, owner, member in
            try self.installApprovalHTTP(app, caller: owner)
            try app.register(collection: PackageSigningDashboardController())
            let fixture = try RegistryCATestFixture()
            let store = FluentSigningStore(database: app.db, validation: .init(now: { RegistryCATestFixture.now }))
            let csr = try RegistryCATestFixture.csr().serializeAsPEM().pemString
            await XCTAssertThrowsErrorAsync(try await store.issue(org: org, caller: member, csrPEM: csr, ca: fixture.ca)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            let request = try await store.issue(org: org, caller: owner, csrPEM: csr, ca: fixture.ca)
            XCTAssertEqual(request.status, .pending)
            XCTAssertEqual(request.certificateStatus, "blocked")
            let initialRoots = try await store.trustRoots(org: org, caller: owner, id: nil)
            XCTAssertTrue(initialRoots.isEmpty)
            await XCTAssertThrowsErrorAsync(try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)) { error in
                XCTAssertEqual(error as? SigningStoreError, .invalidInput)
            }
            _ = try await store.approveCA(org: org, caller: owner, ca: fixture.ca)
            _ = try await store.decideCertificateRequest(org: org, caller: owner, id: request.id, decision: .approved)
            let detail = try await store.certificates(org: org, caller: owner, id: request.certificateID)
            XCTAssertEqual(detail.first?.approvalStatus, "active")
            XCTAssertEqual(detail.first?.eku, ["codeSigning"])
            XCTAssertFalse(detail.first?.serial.isEmpty ?? true)
            await XCTAssertThrowsErrorAsync(try await store.certificates(org: other, caller: owner, id: request.certificateID)) { error in
                XCTAssertEqual(error as? SigningStoreError, .notFound)
            }
            try await store.revoke(org: org, caller: owner, id: request.certificateID, reason: "key compromise")
            await XCTAssertThrowsErrorAsync(try await store.updateCertificate(org: org, caller: owner, id: request.certificateID, status: "active")) { error in
                XCTAssertEqual(error as? SigningStoreError, .conflict)
            }
            let revoked = try await store.certificates(org: org, caller: owner, id: request.certificateID)
            XCTAssertEqual(revoked.first?.status, "revoked")
            // CRL은 구성된 레지스트리 CA가 발급한 인증서만 싣는다.
            let configuredCA = fixture.ca
            app.registryCAProvider = { configuredCA }
            try await app.test(.GET, "api/signing/crl", afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let entries = try JSONDecoder().decode([CRLEntry].self, from: Data(buffer: res.body))
                XCTAssertEqual(entries.count, 1)
                XCTAssertEqual(entries.first?.serial, detail.first?.serial)
                XCTAssertEqual(entries.first?.reason, "key compromise")
            })
        }
    }
}
