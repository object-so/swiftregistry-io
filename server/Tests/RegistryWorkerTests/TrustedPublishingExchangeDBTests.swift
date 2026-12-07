import Fluent
import SQLKit
import XCTVapor
@testable import RegistryCore

final class TrustedPublishingExchangeDBTests: XCTestCase {
    private enum Injected: Error { case issuance }

    private static func issue(on db: any Database) async throws -> UUID {
        let event = try AuditEvent(actorID: nil, actorLabel: "fixture", action: "trusted-publishing.fixture-issuance",
            subject: "fixture", outcome: .success)
        try await event.create(on: db)
        return try event.requireID()
    }

    func testConcurrentTrustedPublishingExchangesIssueAtMostOnce() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let identity = GitHubTrustedPublishing.Verified(tokenID: "synthetic-concurrent-identity", expiresAt: Date().addingTimeInterval(60))
            let exchange: @Sendable () async throws -> UUID? = {
                do { return try await TrustedPublishingExchange.consume(identity, on: app.db, issue: Self.issue) }
                catch TrustedPublishingExchange.Failure.alreadyConsumed { return nil }
            }
            async let first = exchange()
            async let second = exchange()
            let winners = try await [first, second].compactMap(\.self)
            XCTAssertEqual(winners.count, 1)

            let entries = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted-publishing.fixture-issuance").all()
            XCTAssertEqual(try entries.map { try $0.requireID() }, winners)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let consumed = try await sql.raw("SELECT COUNT(*) AS count FROM trusted_publishing_token_uses").first()
            XCTAssertEqual(try consumed?.decode(column: "count", as: Int.self), 1)
        }
    }

    func testFailedTrustedPublishingIssuanceRollsBackTokenUse() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let identity = GitHubTrustedPublishing.Verified(tokenID: "synthetic-retry-identity", expiresAt: Date().addingTimeInterval(60))
            do {
                let _: UUID = try await TrustedPublishingExchange.consume(identity, on: app.db) { transaction in
                    _ = try await Self.issue(on: transaction)
                    throw Injected.issuance
                }
                XCTFail("Failed issuance committed")
            } catch Injected.issuance {}

            let count = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted-publishing.fixture-issuance").count()
            XCTAssertEqual(count, 0)
            let accepted = try await TrustedPublishingExchange.consume(identity, on: app.db, issue: Self.issue)
            let persisted = try await AuditEvent.find(accepted, on: app.db)
            XCTAssertNotNil(persisted)

            let expired = GitHubTrustedPublishing.Verified(tokenID: "synthetic-expired", expiresAt: Date().addingTimeInterval(-1))
            do {
                _ = try await TrustedPublishingExchange.consume(expired, on: app.db, issue: Self.issue)
                XCTFail("Expired identity issued a credential")
            } catch TrustedPublishingExchange.Failure.expired {}
            let retained = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted-publishing.fixture-issuance").count()
            XCTAssertEqual(retained, 1)
        }
    }
}
