import Fluent
import FluentPostgresDriver
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

/// 테스트 전용 Postgres에서만 마이그레이션·원자성·불변성을 확인한다.
final class ReleaseSignatureDBTests: XCTestCase {
    private func withDB(_ body: (Application, FluentPublishStore, UUID, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Postgres 통합 테스트 환경 미설정 — 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<ReleaseSignatureRecord>(), on: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            let org = try Organization(name: "서명 테스트", slug: "signature-test")
            let user = User(email: "signature@example.com", name: "서명자")
            try await org.create(on: app.db)
            try await user.create(on: app.db)
            let orgID = try org.requireID()
            let userID = try user.requireID()
            try await Membership(userID: userID, organizationID: orgID, role: .owner).create(on: app.db)
            let scope = PackageScope(organizationID: orgID, scope: try Scope("acme"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"), visibility: .public)
            try await package.create(on: app.db)
            let token = try Token(organizationID: orgID, userID: userID, name: "ci",
                                  tokenHash: TokenHasher(pepper: "signature-fixture").generate().hash, scopes: [.write])
            try await token.create(on: app.db)
            try await TokenPackageAccess(organizationID: orgID, scopeID: scope.requireID(), packageID: package.requireID(),
                                         tokenID: token.requireID(), permission: .publish).create(on: app.db)
            try await body(app, FluentPublishStore(database: app.db), orgID, userID)
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
        try await app.autoRevert()
        try await app.asyncShutdown()
    }

    private func input(_ app: Application, org: UUID, user: UUID, chain: PackageSignatureTestCertificates, checksum: String = String(repeating: "a", count: 64), byteSize: Int = 3) async throws -> PublishInput {
        let row = try await Token.query(on: app.db).filter(\.$organization.$id == org).first()
        let token = try XCTUnwrap(row)
        return try PublishInput(coordinates: .init(scope: try Scope("acme"), name: try PackageName("tool"), version: try SemanticVersion("1.0.0")),
            identity: .init(tokenID: token.requireID(), userID: user, organizationID: org, actorLabel: "ci", scopes: [.write]),
            checksum: checksum, byteSize: byteSize, storageKey: "acme/tool/1.0.0/source-archive-\(checksum).zip",
            manifests: .init(defaultManifest: .init(filename: "Package.swift", content: "// swift-tools-version:5.9\n", swiftToolsVersion: nil, isDefault: true), versionedManifests: []),
            visibility: .public,
            signature: .init(format: "cms-1.0.0", archive: Data(try chain.sign([1, 2, 3])), metadata: nil, signer: chain.signer,
                             verifiedAgainstRoots: [chain.root.fingerprint]))
    }

    func testAtomicStorageReadAndImmutability() async throws {
        try await withDB { app, store, org, user in
            let chain = try PackageSignatureTestCertificates(intermediate: true)
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            let request = try await self.input(app, org: org, user: user, chain: chain)
            let material = try await store.signingMaterial(request.coordinates, identity: request.identity)
            XCTAssertEqual(material.trustRoots, [chain.root])
            let started = Date()
            try await store.publish(request, storingArchive: {})
            let finished = Date()
            let records = try await ReleaseSignatureRecord.query(on: app.db).all()
            let record = try XCTUnwrap(records.first)
            let releaseCount = try await Release.query(on: app.db).count()
            XCTAssertEqual(releaseCount, 1)
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(record.archiveSignature, request.signature?.archive)
            let response = try await FluentSigningStore(database: app.db).releaseSignature(org: org, caller: user, scope: "acme", name: "tool", version: "1.0.0")
            XCTAssertTrue(response.publisherSignature.present)
            XCTAssertEqual(response.publisherSignature.signerFingerprint, chain.signer.fingerprint)
            let query = FluentPackageQuery(database: app.db)
            let detail = try await query.release(scope: "acme", name: "tool", version: "1.0.0", authorization: .anonymous)
            let archive = try await query.sourceArchive(scope: "acme", name: "tool", version: "1.0.0", authorization: .anonymous)
            XCTAssertEqual(detail.resources.first?.signing, record.signing)
            XCTAssertEqual(archive.signing, record.signing)
            let audits = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(audits.count, 1)
            let audit = try XCTUnwrap(audits.first)
            XCTAssertEqual(audit.action, "package.publish")
            XCTAssertEqual(audit.subject, "acme/tool@1.0.0")
            XCTAssertEqual(audit.detail, "signature=cms-1.0.0;signer=\(chain.signer.fingerprint)")
            XCTAssertEqual(audit.$actor.id, user)
            XCTAssertEqual(audit.actorLabel, "ci")
            XCTAssertEqual(audit.$organization.id, org)
            XCTAssertEqual(audit.organizationLabel, "signature-test")
            let createdAt = try XCTUnwrap(audit.createdAt)
            XCTAssertGreaterThanOrEqual(createdAt, started)
            XCTAssertLessThanOrEqual(createdAt, finished)
            record.signerSubject = "변경 시도"
            await XCTAssertThrowsErrorAsync(try await record.update(on: app.db)) { error in
                XCTAssertEqual(error as? ModelImmutabilityError, .updateNotAllowed(ReleaseSignatureRecord.schema))
            }
            await XCTAssertThrowsErrorAsync(try await record.delete(on: app.db)) { error in
                XCTAssertEqual(error as? ModelImmutabilityError, .deleteNotAllowed(ReleaseSignatureRecord.schema))
            }
            let duplicate = ReleaseSignatureRecord(releaseID: record.$release.id, format: "cms-1.0.0", archiveSignature: record.archiveSignature, metadataSignature: nil, signer: chain.signer)
            await XCTAssertThrowsErrorAsync(try await duplicate.create(on: app.db))
        }
    }

    func testAuditInsertFailureRollsBackEntireSignedPublishGraph() async throws {
        try await withDB { app, store, org, user in
            let chain = try PackageSignatureTestCertificates()
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE audit_events ADD CONSTRAINT reject_publish_audit_fixture CHECK (action <> 'package.publish')").run()
            let scopesBefore = try await PackageScope.query(on: app.db).count()
            let packagesBefore = try await Package.query(on: app.db).count()
            await XCTAssertThrowsErrorAsync(try await store.publish(try await self.input(app, org: org, user: user, chain: chain), storingArchive: {})) { error in
                XCTAssertTrue(String(reflecting: error).contains("23514"), "Actual PostgreSQL CHECK rejection must reach the caller")
            }
            let scopes = try await PackageScope.query(on: app.db).count()
            let packages = try await Package.query(on: app.db).count()
            let releases = try await Release.query(on: app.db).count()
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).count()
            let artifacts = try await Artifact.query(on: app.db).count()
            let manifests = try await ManifestDocument.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(scopes, scopesBefore)
            XCTAssertEqual(packages, packagesBefore)
            XCTAssertEqual(releases, 0)
            XCTAssertEqual(signatures, 0)
            XCTAssertEqual(artifacts, 0)
            XCTAssertEqual(manifests, 0)
            XCTAssertEqual(audits, 0)
            let roots = try await SigningTrustRootRecord.query(on: app.db).count()
            XCTAssertEqual(roots, 1, "Pre-existing signing configuration must survive publish rollback")
        }
    }

    func testFailureRollsBackReleaseAndSignatureTogether() async throws {
        try await withDB { app, store, org, user in
            let chain = try PackageSignatureTestCertificates()
            // 서명 정책의 재확인을 통과해야 서명 레코드를 만드는 데까지 간다(신뢰 루트가 없으면 그 앞에서 거부된다).
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            // 서명 레코드를 만든 뒤 아티팩트 검증에서 실패시켜 전체 트랜잭션을 되돌린다.
            await XCTAssertThrowsErrorAsync(try await store.publish(try await self.input(app, org: org, user: user, chain: chain, byteSize: -1), storingArchive: {}))
            let releases = try await Release.query(on: app.db).count()
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            XCTAssertEqual(signatures, 0)
            XCTAssertEqual(audits, 0)
        }
    }

    /// 서명을 검증한 뒤 저장하기 전에 정책이 바뀌면(신뢰 루트 삭제, 키 폐기) 저장하지 않는다.
    func testPolicyChangeBetweenVerificationAndCommitIsRejected() async throws {
        for status in [SigningCertificateStatus.revoked, .blocked] {
            try await withDB { app, store, org, user in
                let chain = try PackageSignatureTestCertificates(intermediate: true)
                let request = try await self.input(app, org: org, user: user, chain: chain)
                // (1) 검증에 쓴 신뢰 루트가 지금은 없다.
                await XCTAssertThrowsErrorAsync(try await store.publish(request, storingArchive: {})) { error in
                    XCTAssertEqual(error as? PublishStoreError, .signingPolicyChanged)
                }
                // (2) 신뢰 루트는 그대로지만 서명자의 키가 폐기·차단됐다.
                try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
                let rejected = try SigningCertificate(certificate: chain.signer.certificate, kind: .publisherSignature) { _ in status }
                try await SigningCertificateRecord(organizationID: org, signer: rejected, pem: "").create(on: app.db)
                await XCTAssertThrowsErrorAsync(try await store.publish(request, storingArchive: {})) { error in
                    XCTAssertEqual(error as? PublishStoreError, .signingPolicyChanged)
                }
                let releases = try await Release.query(on: app.db).count()
                let signatures = try await ReleaseSignatureRecord.query(on: app.db).count()
                XCTAssertEqual(releases, 0)
                XCTAssertEqual(signatures, 0)
            }
        }
    }
}
