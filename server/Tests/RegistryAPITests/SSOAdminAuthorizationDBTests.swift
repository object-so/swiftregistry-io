import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
import SQLKit
@testable import RegistryAPI

final class SSOAdminAuthorizationDBTests: SSOAdmissionDBTestCase {
    func testAdminCallerCannotReadOrWriteSSOSettings() async throws {
        try await withDB { app, org, owner, tokens, session in
            let spare = User(email: "spare@example.test", name: "Spare")
            try await spare.create(on: app.db)
            let id = try org.requireID()
            try await Membership(userID: spare.requireID(), organizationID: id, role: .owner).create(on: app.db)
            let membership = try await Membership.query(on: app.db).filter(\.$organization.$id == id)
                .filter(\.$user.$id == owner.requireID()).first()
            let row = try XCTUnwrap(membership)
            row.role = .admin
            try await row.update(on: app.db)
            let settings = try await OrganizationSSO.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).count()
            let headers: HTTPHeaders = ["Host": "console.fixture.invalid", "Cookie": "swr_session=\(session)"]
            try await app.test(.GET, "api/orgs/\(id)/sso", headers: headers, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            try await self.put(app, org: org, tokens: tokens, session: session, expected: .forbidden)
            let remaining = try await OrganizationSSO.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(remaining, settings)
            XCTAssertEqual(events, audits)
            row.role = .owner
            try await row.update(on: app.db)
            try await app.test(.GET, "api/orgs/\(id)/sso", headers: headers, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
        }
    }
}
