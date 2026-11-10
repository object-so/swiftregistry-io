import XCTVapor
import Fluent
import SQLKit
import Foundation
@testable import RegistryAPI
@testable import RegistryCore

/// Opt-in two-process browser fixture. Its database and network must be disposable and run-owned.
final class HostMigrationBrowserFixtureTests: XCTestCase {
    private actor Completion {
        var done = false
        var continuation: CheckedContinuation<Void, Never>?
        func wait() async {
            if done { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func finish() {
            done = true
            continuation?.resume()
            continuation = nil
        }
    }

    func testHostMigrationBrowserPhase() async throws {
        guard Environment.get("RUN_HOST_MIGRATION_LIVE_TESTS") == "1" else {
            throw XCTSkip("Host migration requires an owned browser, TLS edge and disposable database.")
        }
        let run = try XCTUnwrap(Environment.get("HOST_MIGRATION_LIVE_RUN_ID"))
        let phase = try XCTUnwrap(Environment.get("HOST_MIGRATION_LIVE_PHASE"))
        guard (12...24).contains(run.utf8.count), run.utf8.allSatisfy({ (97...102).contains($0) || (48...57).contains($0) }),
              ["before", "after"].contains(phase),
              let databaseURL = Environment.get("DATABASE_URL"),
              URL(string: databaseURL)?.lastPathComponent == "swiftregistry_test_host_live_" + run else { throw Abort(.badRequest) }
        let app = try await Application.make(.production)
        let completion = Completion()
        var ownsSchema = false
        do {
            try await configure(app)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            struct Count: Decodable { let count: Int }
            let count = try await sql.raw("SELECT COUNT(*) AS count FROM information_schema.tables WHERE table_schema='public'").first(decoding: Count.self)
            if phase == "before" {
                guard count?.count == 0 else { throw Abort(.conflict) }
                ownsSchema = true
                try await app.autoMigrate()
            } else {
                guard (count?.count ?? 0) > 0 else { throw Abort(.conflict) }
                ownsSchema = true
            }
            let email = "host-live-" + run + "@example.test"
            let passwords = BcryptPasswordHasher(cost: 4)
            app.passwordHasher = passwords
            if phase == "before" {
                let user = User(email: email, name: "Host fixture", passwordHash: try await passwords.hash("host-live-fixture-password"))
                try await user.create(on: app.db)
                let org = try Organization(name: "Host fixture", slug: "host-" + run)
                try await org.create(on: app.db)
                try await Membership(userID: user.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
                let coOwner = User(email: "co-owner-" + run + "@example.test", name: "Co-owner fixture",
                                   passwordHash: try await passwords.hash("co-owner-fixture-password"))
                try await coOwner.create(on: app.db)
                try await Membership(userID: coOwner.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
                let ownerCount = try await Membership.query(on: app.db).filter(\.$organization.$id == org.requireID())
                    .filter(\.$role == .owner).count()
                XCTAssertEqual(ownerCount, 2)
            }
            let savedUser = try await User.query(on: app.db).filter(\.$email == email).first()
            let user = try XCTUnwrap(savedUser)
            let old = try await UserPasskey.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
            if phase == "after" {
                XCTAssertEqual(old.count, 1)
                XCTAssertEqual(old.first?.relyingPartyID, "app.fixture.invalid")
            }
            app.get("api", "__host_fixture", "ready") { _ in ["run": run, "phase": phase] }
            app.post("api", "__host_fixture", "complete") { req async throws -> HTTPStatus in
                guard req.headers.first(name: "X-Host-Fixture") == run else { throw Abort(.forbidden) }
                await completion.finish()
                return .noContent
            }
            // Starting the server directly does not boot Redis lifecycle handlers.
            try await app.asyncBoot()
            try await app.server.start(address: .hostname("0.0.0.0", port: 8080))
            await completion.wait()
            await app.server.shutdown()
            let keys = try await UserPasskey.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
            if phase == "before" {
                XCTAssertEqual(keys.count, 1)
                XCTAssertEqual(keys.first?.relyingPartyID, "app.fixture.invalid")
            } else {
                XCTAssertEqual(keys.count, 2)
                XCTAssertEqual(Set(keys.map(\.relyingPartyID)), ["app.fixture.invalid", "console.fixture.invalid"])
                let preserved = keys.first { $0.id == old.first?.id }
                XCTAssertEqual(preserved?.publicKey, old.first?.publicKey)
                XCTAssertEqual(preserved?.name, old.first?.name)
                try await app.autoRevert()
            }
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            if ownsSchema { try? await app.autoRevert() }
            try? await app.asyncShutdown()
            throw error
        }
    }
}
