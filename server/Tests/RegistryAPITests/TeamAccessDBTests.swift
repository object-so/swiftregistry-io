import Fluent
import FluentPostgresDriver
import Foundation
import PostgresNIO
import RegistryCore
import SQLKit
import Vapor
import XCTest
import XCTVapor
@testable import RegistryAPI

final class TeamAccessDBTests: XCTestCase {
    private enum AuditFailure: Error, Equatable { case injected }

    private struct RejectTeamAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on database: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: database)
            if model.action.hasPrefix("team.") { throw AuditFailure.injected }
        }
    }

    private func withDB(_ body: (Application, any SQLDatabase) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Team access PostgreSQL integration tests are not enabled.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await body(app, sql)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }

    private func fixture(_ app: Application) async throws -> (UUID, UUID, UUID, UUID) {
        let a = try Organization(name: "A", slug: "team-a")
        let b = try Organization(name: "B", slug: "team-b")
        try await a.create(on: app.db)
        try await b.create(on: app.db)
        let user = User(email: "team-fixture@example.invalid", name: "Fixture")
        try await user.create(on: app.db)
        let membershipA = Membership(userID: try user.requireID(), organizationID: try a.requireID(), role: .member)
        let membershipB = Membership(userID: try user.requireID(), organizationID: try b.requireID(), role: .owner)
        try await membershipA.create(on: app.db)
        try await membershipB.create(on: app.db)
        return try (a.requireID(), b.requireID(), membershipA.requireID(), membershipB.requireID())
    }

    private func rejects(_ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Expected database constraint rejection", file: file, line: line)
        } catch {
            let state = (error as? PSQLError)?.serverInfo?[.sqlState]
            XCTAssertTrue(["23503", "23505", "23514"].contains(state ?? ""), "Expected FK, unique or CHECK violation", file: file, line: line)
        }
    }

    func testTeamMembershipIsTenantBoundAndUnique() async throws {
        try await withDB { app, sql in
            let (a, b, memberA, memberB) = try await self.fixture(app)
            let team = UUID()
            try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: team),\(bind: a),'Platform')").run()
            await self.rejects {
                try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberB))").run()
            }
            await self.rejects {
                try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: b),\(bind: team),\(bind: memberB))").run()
            }
            try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberA))").run()
            await self.rejects {
                try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberA))").run()
            }
            let row = try await sql.raw("SELECT count(*) AS count FROM team_memberships").first()
            XCTAssertEqual(try row?.decode(column: "count", as: Int.self), 1)
            let membership = try await Membership.find(memberA, on: app.db)
            XCTAssertEqual(membership?.role, .member, "Joining a team cannot promote the organization role")
        }
    }

    func testDepartureAndSameUserRejoinDoNotRestoreTeamMembership() async throws {
        try await withDB { app, sql in
            let (a, _, memberA, _) = try await self.fixture(app)
            let found = try await Membership.find(memberA, on: app.db)
            let membership = try XCTUnwrap(found)
            let userID = membership.$user.id, team = UUID()
            try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: team),\(bind: a),'Platform')").run()
            try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberA))").run()
            try await membership.delete(on: app.db)
            try await Membership(userID: userID, organizationID: a, role: .member).create(on: app.db)
            let row = try await sql.raw("SELECT count(*) AS count FROM team_memberships").first()
            XCTAssertEqual(try row?.decode(column: "count", as: Int.self), 0)
            await self.rejects {
                try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberA))").run()
            }
        }
    }

    func testTeamNamesAreTenantScopedAndRejectMalformedRawWrites() async throws {
        try await withDB { app, sql in
            let (a, b, _, _) = try await self.fixture(app)
            for org in [a, b] {
                try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: UUID()),\(bind: org),'Platform')").run()
            }
            await self.rejects {
                try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: UUID()),\(bind: a),'Platform')").run()
            }
            for name in ["", " ", " Platform", "Platform ", "Team\nName", String(repeating: "a", count: 101)] {
                await self.rejects {
                    try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: UUID()),\(bind: a),\(bind: name))").run()
                }
            }
        }
    }

    func testTeamDeletionAndRecreationDoNotRestoreMemberships() async throws {
        try await withDB { app, sql in
            let (a, _, memberA, _) = try await self.fixture(app)
            let team = UUID()
            try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: team),\(bind: a),'Platform')").run()
            try await sql.raw("INSERT INTO team_memberships (id,organization_id,team_id,membership_id) VALUES (\(bind: UUID()),\(bind: a),\(bind: team),\(bind: memberA))").run()
            try await sql.raw("DELETE FROM teams WHERE id = \(bind: team)").run()
            try await sql.raw("INSERT INTO teams (id,organization_id,name) VALUES (\(bind: UUID()),\(bind: a),'Platform')").run()
            let row = try await sql.raw("SELECT count(*) AS count FROM team_memberships").first()
            XCTAssertEqual(try row?.decode(column: "count", as: Int.self), 0)
        }
    }

    func testMigrationPreservesMembershipsAndLegacyCredentialScopes() async throws {
        try await withDB { app, sql in
            try await CreatePackageAccess().revert(on: app.db)
            try await CreateTeams().revert(on: app.db)
            let (a, _, memberA, memberB) = try await self.fixture(app)
            let row = try await Membership.find(memberA, on: app.db)
            let userID = try XCTUnwrap(row).$user.id
            let token = try Token(organizationID: a, name: "Legacy org fixture",
                                  tokenHash: String(repeating: "a", count: 64), scopes: [.read, .write])
            let userToken = try Token(organizationID: a, userID: userID, name: "Legacy user fixture",
                                      tokenHash: String(repeating: "b", count: 64), scopes: [.packageRead])
            do {
                try await token.create(on: app.db)
                try await userToken.create(on: app.db)
                let tokenID = try token.requireID(), userTokenID = try userToken.requireID()
                try await CreateTeams().prepare(on: app.db)
                try await CreatePackageAccess().prepare(on: app.db)
                let unchangedToken = try await Token.find(tokenID, on: app.db)
                let unchangedUserToken = try await Token.find(userTokenID, on: app.db)
                let unchangedMember = try await Membership.find(memberA, on: app.db)
                let unchangedOwner = try await Membership.find(memberB, on: app.db)
                XCTAssertEqual(unchangedToken?.scopesRaw, "read,write")
                XCTAssertNil(unchangedToken?.$user.id)
                XCTAssertEqual(unchangedUserToken?.scopesRaw, "package:read")
                XCTAssertEqual(unchangedUserToken?.$user.id, userID)
                XCTAssertEqual(unchangedMember?.role, .member)
                XCTAssertEqual(unchangedOwner?.role, .owner)
                let teams = try await sql.raw("SELECT count(*) AS count FROM teams").first()
                XCTAssertEqual(try teams?.decode(column: "count", as: Int.self), 0)
                let relations = try await sql.raw("SELECT count(*) AS count FROM team_memberships").first()
                XCTAssertEqual(try relations?.decode(column: "count", as: Int.self), 0)
            } catch {
                try? await Token.query(on: app.db).filter(\.$organization.$id == a).delete()
                throw error
            }
            // Older scope migrations intentionally refuse granular rows when reverting.
            try await Token.query(on: app.db).filter(\.$organization.$id == a).delete()
        }
    }

    func testTeamRoutesEnforceSessionCSRFCurrentOwnerAndObjectTenant() async throws {
        try await withDB { app, _ in
            let (a, b, memberA, memberB) = try await self.fixture(app)
            let owner = User(email: "team-owner@example.invalid", name: "Owner")
            try await owner.create(on: app.db)
            let ownerID = try owner.requireID()
            let ownerMembership = Membership(userID: ownerID, organizationID: a, role: .owner)
            try await ownerMembership.create(on: app.db)
            let member = try await Membership.find(memberA, on: app.db)
            let otherOwner = try await Membership.find(memberB, on: app.db)
            let memberID = try XCTUnwrap(member).$user.id
            let otherOwnerID = try XCTUnwrap(otherOwner).$user.id
            let hasher = try TokenHasher(pepper: "team-route-fixture")
            app.tokenHasher = hasher
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!)
            configureSessionStore(app)
            RegistryRouting.installProblemRenderer(app)
            app.middleware.use(DashboardCachePolicyMiddleware())
            try app.register(collection: TeamController())
            var sessions: [UUID: String] = [:]
            for userID in [ownerID, memberID, otherOwnerID] {
                let generated = hasher.generate()
                try await Session(userID: userID, tokenHash: generated.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
                sessions[userID] = generated.plaintext
            }
            let ownerCookie = try XCTUnwrap(sessions[ownerID])
            struct Input: Content { let name: String }
            let path = "api/orgs/\(a)/teams"
            try await app.test(.GET, path, afterResponse: { response async in
                XCTAssertEqual(response.status, .unauthorized)
                XCTAssertTrue(response.headers[.cacheControl].joined().contains("no-store"))
            })
            try await app.test(.POST, path, beforeRequest: { request in
                request.headers.cookie = [SessionCookie.name: .init(string: ownerCookie)]
                try request.content.encode(Input(name: "Platform"))
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            for userID in [memberID, otherOwnerID] {
                let cookie = try XCTUnwrap(sessions[userID])
                try await app.test(.POST, path, beforeRequest: { request in
                    request.headers.cookie = [SessionCookie.name: .init(string: cookie)]
                    request.addCSRF(hasher: hasher, production: false)
                    try request.content.encode(Input(name: "Platform"))
                }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            }
            try await app.test(.POST, path, beforeRequest: { request in
                request.headers.cookie = [SessionCookie.name: .init(string: ownerCookie)]
                request.addCSRF(hasher: hasher, production: false)
                try request.content.encode(Input(name: "Platform"))
            }, afterResponse: { response async in
                XCTAssertEqual(response.status, .created)
                XCTAssertEqual(try response.content.decode(TeamSummary.self).name, "Platform")
                XCTAssertTrue(response.headers[.cacheControl].joined().contains("no-store"))
            })
            let team = try await Team.query(on: app.db).first()
            let teamID = try XCTUnwrap(team).requireID()
            try await app.test(.PATCH, "api/orgs/\(b)/teams/\(teamID)", beforeRequest: { request in
                request.headers.cookie = [SessionCookie.name: .init(string: try XCTUnwrap(sessions[otherOwnerID]))]
                request.addCSRF(hasher: hasher, production: false)
                try request.content.encode(Input(name: "Tampered"))
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            ownerMembership.role = .admin
            try await ownerMembership.update(on: app.db)
            try await app.test(.GET, path, beforeRequest: { request in
                request.headers.cookie = [SessionCookie.name: .init(string: ownerCookie)]
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "team.created").all()
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.$actor.id, ownerID)
            XCTAssertEqual(events.first?.subject, teamID.uuidString)
        }
    }

    func testTeamStoreMembershipChangesAreIdempotentAndDoNotChangeOrganizationRole() async throws {
        try await withDB { app, _ in
            let (a, _, memberA, _) = try await self.fixture(app)
            let owner = User(email: "team-manager@example.invalid", name: "Owner")
            try await owner.create(on: app.db)
            let ownerID = try owner.requireID()
            try await Membership(userID: ownerID, organizationID: a, role: .owner).create(on: app.db)
            let store = FluentOrgStore(database: app.db)
            let team = try await store.createTeam(org: a, caller: ownerID, name: "Platform")
            let found = try await Membership.find(memberA, on: app.db)
            let member = try XCTUnwrap(found)
            for _ in 0..<2 {
                try await store.addTeamMember(org: a, caller: ownerID, teamID: team.id, userID: member.$user.id)
            }
            let members = try await store.listTeamMembers(org: a, caller: ownerID, teamID: team.id)
            XCTAssertEqual(members.count, 1)
            XCTAssertEqual(members.first?.membershipID, memberA)
            XCTAssertEqual(members.first?.role, .member)
            _ = try await store.renameTeam(org: a, caller: ownerID, teamID: team.id, name: "SDK")
            _ = try await store.renameTeam(org: a, caller: ownerID, teamID: team.id, name: "SDK")
            let listed = try await store.listTeams(org: a, caller: ownerID)
            XCTAssertEqual(listed.map(\.name), ["SDK"])
            try await store.removeTeamMember(org: a, caller: ownerID, teamID: team.id, membershipID: memberA)
            let empty = try await store.listTeamMembers(org: a, caller: ownerID, teamID: team.id)
            XCTAssertTrue(empty.isEmpty)
            let preserved = try await Membership.find(memberA, on: app.db)
            XCTAssertEqual(preserved?.role, .member)
            let added = try await AuditEvent.query(on: app.db).filter(\.$action == "team.member.added").all()
            XCTAssertEqual(added.count, 1)
            XCTAssertEqual(added.first?.detail, "membershipID=\(memberA.uuidString)")
            let renamed = try await AuditEvent.query(on: app.db).filter(\.$action == "team.renamed").count()
            XCTAssertEqual(renamed, 1)
            try await store.deleteTeam(org: a, caller: ownerID, teamID: team.id)
            let remaining = try await store.listTeams(org: a, caller: ownerID)
            XCTAssertTrue(remaining.isEmpty)
        }
    }

    func testRequiredAuditFailureRollsBackTeamCreation() async throws {
        try await withDB { app, _ in
            let (a, _, _, _) = try await self.fixture(app)
            let owner = User(email: "audit-team-owner@example.invalid", name: "Owner")
            try await owner.create(on: app.db)
            let ownerID = try owner.requireID()
            try await Membership(userID: ownerID, organizationID: a, role: .owner).create(on: app.db)
            app.databases.middleware.use(RejectTeamAuditInsert(), on: .psql)
            do {
                _ = try await FluentOrgStore(database: app.db).createTeam(org: a, caller: ownerID, name: "Platform")
                XCTFail("A permission mutation must not commit without its required audit")
            } catch {
                XCTAssertEqual(error as? AuditFailure, .injected)
            }
            let teams = try await Team.query(on: app.db).count()
            XCTAssertEqual(teams, 0)
        }
    }
}
