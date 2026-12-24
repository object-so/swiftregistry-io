import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import XCTVapor

final class OperatorQuarantineAuditFailureDBTests: OperatorDBTestCase {
    func testQuarantineAndReleaseRollBackWhenAuditInsertFails() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let signer = try await self.signingOperator(app, tokens: tokens)
            let organization = try Organization(name: "Quarantine fixture", slug: "quarantine-fixture")
            try await organization.create(on: app.db)
            let scope = try PackageScope(organizationID: organization.requireID(), scope: Scope("fixture"))
            try await scope.create(on: app.db)
            let package = try Package(scopeID: scope.requireID(), name: PackageName("quarantine"), visibility: .public)
            try await package.create(on: app.db)
            let release = try Release(packageID: package.requireID(), version: SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            let releaseID = try release.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)

            for (step, quarantined) in [true, false].enumerated() {
                let success = quarantined ? "operator.release.quarantined" : "operator.release.restored"
                let action = OperatorSensitiveAction.releaseQuarantine(releaseID: releaseID, quarantined: quarantined, reason: "Fixture review")
                let before = try await ReleaseQuarantine.find(releaseID, on: app.db)
                XCTAssertEqual(before == nil, quarantined)
                func submit(expecting status: HTTPResponseStatus) async throws {
                    let proof = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                        session: signer.plaintext, actorID: signer.id, action: action)
                    _ = try await self.finishSupplyChainAction(app, action: action, challenge: proof, tokens: tokens, origin: origin,
                        actor: signer.id, session: signer.plaintext, key: signer.key, credentialID: signer.credentialID,
                        counter: UInt32(step + 1), expected: status)
                }

                try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT fixture_no_quarantine_audit CHECK (action <> \(literal: success))").run()
                try await submit(expecting: .unauthorized)
                let after = try await ReleaseQuarantine.find(releaseID, on: app.db)
                XCTAssertEqual(after?.createdAt, before?.createdAt, success)
                let visible = try await FluentPackageQuery(database: app.db)
                    .listReleases(scope: "fixture", name: "quarantine", authorization: .anonymous)
                XCTAssertEqual(visible.releases.count, quarantined ? 1 : 0, success)
                let key = try await OperatorPasskey.find(signer.passkey.id, on: app.db)
                XCTAssertEqual(key?.signCount, Int64(step), success)
                let successes = try await self.events(app, success)
                XCTAssertTrue(successes.isEmpty)
                let denials = try await self.events(app, "operator.action.denied")
                XCTAssertEqual(denials.count, step + 1)
                XCTAssertTrue(denials.allSatisfy { $0.actorID == signer.id && $0.subjectID == releaseID })

                // The same request succeeds once the audit can be stored, so the audit failure was the cause.
                try await sql.raw("ALTER TABLE operator_audit_events DROP CONSTRAINT fixture_no_quarantine_audit").run()
                try await submit(expecting: .ok)
                let changed = try await ReleaseQuarantine.find(releaseID, on: app.db)
                XCTAssertEqual(changed != nil, quarantined)
                let recorded = try await self.events(app, success)
                XCTAssertEqual(recorded.map(\.subjectID), [releaseID])
            }
        }
    }
}
