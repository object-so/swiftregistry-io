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
            _ = try await store.updateCertificate(org: org, caller: owner, id: second.id, status: "blocked")
            let values = try await store.certificates(org: org, caller: owner, id: nil)
            XCTAssertEqual(values.map(\.status), ["blocked", "blocked"])
            XCTAssertEqual(values.map(\.decision), ["blocked", "blocked"])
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
}
