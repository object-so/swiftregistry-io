import Fluent
import FluentPostgresDriver
import RegistryTestSupport
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class SigningPolicyDBTests: XCTestCase {
    private func withDB(_ body: (Application, UUID, UUID, RegistryCore.Package) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Postgres 통합 테스트 환경 미설정 — 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            let org = try Organization(name: "정책 테스트", slug: "policy-test")
            let user = User(email: "policy@example.com", name: "소유자")
            try await org.create(on: app.db)
            try await user.create(on: app.db)
            let orgID = try org.requireID(), userID = try user.requireID()
            try await Membership(userID: userID, organizationID: orgID, role: .owner).create(on: app.db)
            let scope = PackageScope(organizationID: orgID, scope: try Scope("acme"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"), visibility: .private)
            try await package.create(on: app.db)
            try await body(app, orgID, userID, package)
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
        try await app.autoRevert()
        try await app.asyncShutdown()
    }

    private func input(org: UUID, user: UUID, signature: PublishSignature? = nil, version: String = "1.0.0") throws -> PublishInput {
        PublishInput(coordinates: .init(scope: try Scope("acme"), name: try PackageName("tool"), version: try SemanticVersion(version)),
            identity: .init(userID: user, organizationID: org, actorLabel: "ci", scopes: [.write]),
            checksum: String(repeating: "a", count: 64), byteSize: 3, storageKey: "acme/tool/\(version)/source-archive-\(String(repeating: "a", count: 64)).zip",
            manifests: .init(defaultManifest: .init(filename: "Package.swift", content: "// swift-tools-version:5.9\n", swiftToolsVersion: nil, isDefault: true), versionedManifests: []),
            signature: signature)
    }

    private enum AuditInsertFailure: Error, Equatable { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testPolicyChangesPersistRequiredAuditEvents() async throws {
        try await withDB { app, org, user, _ in
            let store = FluentSigningStore(database: app.db, clientIP: "203.0.113.9")
            let first = SigningPolicyInput(requireSignature: true, enforcement: "reject", allowedSigners: [String(repeating: "A", count: 64)])
            let second = SigningPolicyInput(requireSignature: false, enforcement: "warn", allowedSigners: [])
            _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "ACME", name: "TOOL", input: first)
            _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool", input: second)
            _ = try await store.deleteSigningPolicy(org: org, caller: user, scope: "acme", name: "tool")
            _ = try await store.deleteSigningPolicy(org: org, caller: user, scope: "acme", name: "tool")
            let events = try await AuditEvent.query(on: app.db).sort(\.$createdAt).all()
            XCTAssertEqual(events.map(\.action), ["signing.policy.updated", "signing.policy.updated", "signing.policy.deleted"])
            XCTAssertEqual(events.map(\.detail), [SigningPolicyInput(try first.policy()).auditDetail, second.auditDetail, second.auditDetail])
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "policy-test")
                XCTAssertEqual(event.$actor.id, user)
                XCTAssertEqual(event.actorLabel, "policy@example.com")
                XCTAssertEqual(event.subject, "acme/tool")
                XCTAssertNotNil(event.createdAt)
                XCTAssertEqual(event.ip, "203.0.113.9")
            }
        }
    }

    func testPolicyChangesRollBackWhenAuditInsertFails() async throws {
        for operation in ["create", "replace", "delete"] {
            try await withDB { app, org, user, package in
                let previous = try SigningPolicyInput(requireSignature: true, enforcement: "reject", allowedSigners: []).policy()
                if operation != "create" {
                    try await PackageSigningPolicyRecord(packageID: package.requireID(), policy: previous).create(on: app.db)
                }
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentSigningStore(database: app.db)
                do {
                    if operation == "delete" {
                        _ = try await store.deleteSigningPolicy(org: org, caller: user, scope: "acme", name: "tool")
                    } else {
                        _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                            input: .init(requireSignature: false, enforcement: "warn", allowedSigners: []))
                    }
                    XCTFail("Policy mutation must fail when its required audit insert fails: \(operation)")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let persisted = try await store.signingPolicy(org: org, caller: user, scope: "acme", name: "tool")
                XCTAssertEqual(persisted, operation == "create" ? nil : previous)
                let events = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(events, 0)
            }
        }
    }

    func testPolicyMigrationUniqueAndMutable() async throws {
        try await withDB { app, org, user, package in
            let store = FluentSigningStore(database: app.db)
            let before = try await store.signingPolicy(org: org, caller: user, scope: "acme", name: "tool")
            XCTAssertNil(before)
            let first = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: true, enforcement: "reject", allowedSigners: [String(repeating: "A", count: 64)]))
            XCTAssertEqual(first.allowedSigners, [String(repeating: "a", count: 64)])
            let model = try await PackageSigningPolicyRecord.query(on: app.db).first()
            XCTAssertNotNil(model?.createdAt)
            XCTAssertNotNil(model?.updatedAt)
            await XCTAssertThrowsErrorAsync(try await PackageSigningPolicyRecord(packageID: package.requireID(), policy: first).create(on: app.db))
            // DB CHECK 는 알 수 없는 enforcement 도 막는다.
            let invalid = try XCTUnwrap(model)
            invalid.enforcement = "unknown"
            await XCTAssertThrowsErrorAsync(try await invalid.update(on: app.db)) { error in
                XCTAssertTrue(String(reflecting: error).contains("23514"))
            }
            invalid.enforcement = "reject"
            invalid.allowedSigners = Array(repeating: String(repeating: "a", count: 64), count: 101)
            await XCTAssertThrowsErrorAsync(try await invalid.update(on: app.db)) { error in
                XCTAssertTrue(String(reflecting: error).contains("23514"))
            }
            let replacement = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: false, enforcement: "warn", allowedSigners: []))
            let after = try await store.signingPolicy(org: org, caller: user, scope: "acme", name: "tool")
            XCTAssertEqual(after, replacement)
            let count = try await PackageSigningPolicyRecord.query(on: app.db).count()
            XCTAssertEqual(count, 1)
            _ = try await store.deleteSigningPolicy(org: org, caller: user, scope: "acme", name: "tool")
            let deleted = try await store.signingPolicy(org: org, caller: user, scope: "acme", name: "tool")
            XCTAssertNil(deleted)
        }
    }

    func testPolicyAddedAfterPreflightRejectsUnsignedAndRollsBack() async throws {
        try await withDB { app, org, user, _ in
            let publish = FluentPublishStore(database: app.db)
            let request = try self.input(org: org, user: user)
            try await publish.reserve(request.coordinates, identity: request.identity)
            let decision = try await publish.checkSigningPolicy(request.coordinates, identity: request.identity, signer: nil)
            XCTAssertEqual(decision, .allow)
            _ = try await FluentSigningStore(database: app.db).updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: true, enforcement: "reject", allowedSigners: []))
            await XCTAssertThrowsErrorAsync(try await publish.publish(request, storingArchive: {})) { error in
                XCTAssertEqual(error as? PublishStoreError, .signingPolicyRejected(.unsigned))
            }
            let releases = try await Release.query(on: app.db).count()
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).count()
            let artifacts = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            XCTAssertEqual(signatures, 0)
            XCTAssertEqual(artifacts, 0)
        }
    }

    func testPolicyReplacedAfterPreflightRejectsSignedAndRollsBack() async throws {
        try await withDB { app, org, user, _ in
            let chain = try PackageSignatureTestCertificates()
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            let signature = PublishSignature(format: "cms-1.0.0", archive: Data(try chain.sign([1, 2, 3])), metadata: nil,
                signer: chain.signer, verifiedAgainstRoots: [chain.root.fingerprint])
            let request = try self.input(org: org, user: user, signature: signature)
            let store = FluentSigningStore(database: app.db)
            _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: true, enforcement: "reject", allowedSigners: [chain.signer.publicKeyFingerprint]))
            let publish = FluentPublishStore(database: app.db)
            let decision = try await publish.checkSigningPolicy(request.coordinates, identity: request.identity, signer: chain.signer)
            XCTAssertEqual(decision, .allow)
            _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: true, enforcement: "reject", allowedSigners: [String(repeating: "a", count: 64)]))
            await XCTAssertThrowsErrorAsync(try await publish.publish(request, storingArchive: {})) { error in
                XCTAssertEqual(error as? PublishStoreError, .signingPolicyRejected(.signerNotAllowed))
            }
            let releases = try await Release.query(on: app.db).count()
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            XCTAssertEqual(signatures, 0)
            // warn 은 저장하고 최종 결과를 반환한다.
            _ = try await store.updateSigningPolicy(org: org, caller: user, scope: "acme", name: "tool",
                input: .init(requireSignature: true, enforcement: "warn", allowedSigners: [String(repeating: "a", count: 64)]))
            let warning = try await publish.publish(request, storingArchive: {})
            XCTAssertEqual(warning, .warn(.signerNotAllowed))
            _ = try await store.deleteSigningPolicy(org: org, caller: user, scope: "acme", name: "tool")
            let unrestricted = try await publish.publish(self.input(org: org, user: user, version: "2.0.0"), storingArchive: {})
            XCTAssertEqual(unrestricted, .allow)
        }
    }
}
