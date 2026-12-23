import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

final class OrgAdminAuthorizationDBTests: OrgStoreDBTestCase {
    func testAdminCallerCannotUseOwnerOnlyAuditTokenAndMemberListing() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let admin = try await self.seedUser(app, "admin@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            try await Membership(userID: admin, organizationID: org, role: .admin).create(on: app.db)
            try await self.seedAudit(app, org: org, slug: "acme", action: "a", subject: "s")
            let store = FluentOrgStore(database: app.db)
            func cleanup() async throws {
                try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
            }
            do {
                let token = try await store.createTokenAsOwner(org: org, caller: owner, name: "ci", tokenHash: self.dummyHash("ci"), scopes: [.packagePublish], expiresAt: nil)
                let before = try await AuditEvent.query(on: app.db).count()
                await XCTAssertThrowsErrorAsync(try await store.listAuditEvents(org: org, caller: admin, action: nil, page: 1, perPage: 50)) { error in
                    XCTAssertEqual(error as? OrgStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await store.listTokensAsOwner(org: org, caller: admin)) { error in
                    XCTAssertEqual(error as? OrgStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await store.listMembersAsOwner(org: org, caller: admin)) { error in
                    XCTAssertEqual(error as? OrgStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await store.createTokenAsOwner(org: org, caller: admin, name: "other", tokenHash: self.dummyHash("other"), scopes: [.packagePublish], expiresAt: nil)) { error in
                    XCTAssertEqual(error as? OrgStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await store.revokeTokenAsOwner(org: org, caller: admin, tokenID: token.id)) { error in
                    XCTAssertEqual(error as? OrgStoreError, .notFound)
                }
                let rows = try await Token.query(on: app.db).filter(\.$organization.$id == org).all()
                XCTAssertEqual(rows.map(\.id), [token.id])
                XCTAssertNil(rows.first?.revokedAt)
                let after = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(after, before)
                _ = try await store.listAuditEvents(org: org, caller: owner, action: nil, page: 1, perPage: 50)
                _ = try await store.listTokensAsOwner(org: org, caller: owner)
                _ = try await store.listMembersAsOwner(org: org, caller: owner)
                _ = try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: token.id)
            } catch {
                try await cleanup(); throw error
            }
            try await cleanup()
        }
    }
}
