import Fluent
import RegistryCore
import SQLKit
import XCTVapor
@testable import RegistryAPI

final class TrustedPublisherRegistrationDBTests: XCTestCase {
    func testActivationRequiresCurrentPendingRevisionAndRollsBackWithTransaction() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let organizationID = try await package.$scope.get(on: app.db).$organization.id
            let packageID = try package.requireID()
            let sql = try PublishJobs.sql(app.db)
            let id = UUID()
            let inserted = try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json, disabled_at)
                VALUES (\(bind: id), \(bind: organizationID), \(bind: packageID), '{}', now()) RETURNING epoch
                """).first()
            let originalEpoch = try XCTUnwrap(inserted).decode(column: "epoch", as: UUID.self)
            let changed = try await sql.raw("""
                UPDATE trusted_publisher_registrations SET policy_json = '{"changed":true}'
                WHERE id = \(bind: id) RETURNING epoch
                """).first()
            let epoch = try XCTUnwrap(changed).decode(column: "epoch", as: UUID.self)
            XCTAssertNotEqual(originalEpoch, epoch)

            try await Self.assertActivationRejected(id: id, epoch: originalEpoch, on: app.db)
            enum Rollback: Error { case auditFailure }
            do {
                try await app.db.transaction { tx in
                    try await OperatorAuthController.activateTrustedPublisher(id, epoch: epoch, on: PublishJobs.sql(tx))
                    throw Rollback.auditFailure
                }
                XCTFail("Activation transaction should have rolled back")
            } catch Rollback.auditFailure {}

            try await app.db.transaction { tx in
                try await OperatorAuthController.activateTrustedPublisher(id, epoch: epoch, on: PublishJobs.sql(tx))
            }
            let active = try await sql.raw("""
                SELECT epoch FROM trusted_publisher_registrations WHERE id = \(bind: id) AND disabled_at IS NULL
                """).first()
            let activeEpoch = try XCTUnwrap(active).decode(column: "epoch", as: UUID.self)
            XCTAssertNotEqual(epoch, activeEpoch)
            try await Self.assertActivationRejected(id: id, epoch: activeEpoch, on: app.db)

            let revoked = try await sql.raw("""
                UPDATE trusted_publisher_registrations SET disabled_at = now(), revoked_at = now()
                WHERE id = \(bind: id) RETURNING epoch
                """).first()
            try await Self.assertActivationRejected(id: id,
                epoch: XCTUnwrap(revoked).decode(column: "epoch", as: UUID.self), on: app.db)
        }
    }

    private static func assertActivationRejected(id: UUID, epoch: UUID, on database: any Database) async throws {
        do {
            try await database.transaction { tx in
                try await OperatorAuthController.activateTrustedPublisher(id, epoch: epoch, on: PublishJobs.sql(tx))
            }
            XCTFail("Registration should be ineligible for approval")
        } catch let error as Abort {
            XCTAssertEqual(error.status, .conflict)
        }
    }

    func testOnlyCurrentOwnerCanRequestOrRevokeTrustedPublisher() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let orgID = try await package.$scope.get(on: app.db).$organization.id
            let packageID = try package.requireID()
            let owner = User(email: "trusted-owner@example.invalid", name: "Owner")
            try await owner.create(on: app.db)
            let caller = try owner.requireID()
            let membership = Membership(userID: caller, organizationID: orgID, role: .owner)
            try await membership.create(on: app.db)
            let secondOwner = User(email: "trusted-backup-owner@example.invalid", name: "Second owner")
            try await secondOwner.create(on: app.db)
            let secondOwnerID = try secondOwner.requireID()
            try await Membership(userID: secondOwnerID, organizationID: orgID, role: .owner).create(on: app.db)

            let other = try Organization(name: "Other", slug: "trusted-other")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            try await Membership(userID: caller, organizationID: otherID, role: .admin).create(on: app.db)
            try await Membership(userID: secondOwnerID, organizationID: otherID, role: .owner).create(on: app.db)
            let otherScope = PackageScope(organizationID: otherID, scope: try Scope("other"))
            try await otherScope.create(on: app.db)
            let foreignPackage = RegistryCore.Package(scopeID: try otherScope.requireID(), name: try PackageName("tool"))
            try await foreignPackage.create(on: app.db)
            let foreignID = try foreignPackage.requireID()

            let hasher = try TokenHasher(pepper: "trusted-publishing-registration-fixture")
            app.tokenHasher = hasher
            app.sessionStoreFactory = { request in FluentSessionStore(database: request.db) }
            let token = hasher.generate()
            try await Session(userID: caller, tokenHash: token.hash, expiresAt: Date().addingTimeInterval(600)).create(on: app.db)
            app.registryBaseURL = "https://registry.fixture.invalid"
            try app.register(collection: TrustedPublisherRegistrationController())

            let csrf = DashboardCSRF.token(hasher: hasher, session: token.plaintext)
            let prepare: @Sendable (UUID, Bool, inout XCTHTTPRequest) throws -> Void = { package, includeCSRF, request in
                var cookies = HTTPCookies()
                cookies[SessionCookie.name] = .init(string: token.plaintext)
                if includeCSRF {
                    cookies[DashboardCSRF.cookieName(production: false)] = .init(string: csrf)
                    request.headers.replaceOrAdd(name: DashboardCSRF.header, value: csrf)
                }
                request.headers.cookie = cookies
                if request.method == .POST {
                    try request.content.encode([
                        "packageID": package.uuidString, "subject": "repo:fixture/release:ref:refs/tags/v1.2.3",
                        "repositoryID": "123", "repositoryOwnerID": "456", "workflowRef": "fixture/release/.github/workflows/release.yml@refs/tags/v1.2.3",
                        "ref": "refs/tags/v1.2.3", "refType": "tag", "event": "push", "runnerEnvironment": "self-hosted",
                    ], as: .json)
                }
            }
            let ownPath = "api/orgs/\(orgID)/trusted-publishers"
            let foreignPath = "api/orgs/\(otherID)/trusted-publishers"
            try await app.test(.POST, ownPath, beforeRequest: { try prepare(packageID, false, &$0) }) { result async in
                XCTAssertEqual(result.status, .forbidden)
            }
            try await app.test(.POST, foreignPath, beforeRequest: { try prepare(foreignID, true, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.POST, ownPath, beforeRequest: { try prepare(foreignID, true, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }

            try await app.test(.POST, ownPath, beforeRequest: { try prepare(packageID, true, &$0) }) { result async throws in
                XCTAssertEqual(result.status, .created)
                XCTAssertEqual(result.headers.first(name: .cacheControl), "private, no-store")
                let body = try result.content.decode([String: String].self)
                let id = try XCTUnwrap(body["id"])
                XCTAssertEqual(body["status"], "pending")
                XCTAssertEqual(body["audience"], "https://registry.fixture.invalid/api/publish/trusted/\(id.lowercased())/exchange")
            }
            let sql = try PublishJobs.sql(app.db)
            let registration = try await sql.raw("""
                SELECT id FROM trusted_publisher_registrations
                WHERE organization_id = \(bind: orgID) AND disabled_at IS NOT NULL AND revoked_at IS NULL
                """).first()
            let id = try XCTUnwrap(registration).decode(column: "id", as: UUID.self)
            let revoke = "\(ownPath)/\(id)"
            try await app.test(.DELETE, "\(foreignPath)/\(id)", beforeRequest: { try prepare(packageID, true, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            for _ in 0..<2 {
                try await app.test(.DELETE, revoke, beforeRequest: { try prepare(packageID, true, &$0) }) { result async in
                    XCTAssertEqual(result.status, .noContent)
                }
            }
            try await app.test(.GET, ownPath, beforeRequest: { try prepare(packageID, false, &$0) }) { result async throws in
                XCTAssertEqual(result.status, .ok)
                let rows = try result.content.decode([[String: String]].self)
                XCTAssertEqual(rows.map { $0["status"] }, ["revoked"])
            }
            let actions = try await AuditEvent.query(on: app.db)
                .filter(\.$subject == id.uuidString).all().map(\.action).sorted()
            XCTAssertEqual(actions, ["trusted_publishing.registration.requested", "trusted_publishing.registration.revoked"])

            membership.role = .admin
            try await membership.update(on: app.db)
            try await app.test(.POST, ownPath, beforeRequest: { try prepare(packageID, true, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
        }
    }
}
