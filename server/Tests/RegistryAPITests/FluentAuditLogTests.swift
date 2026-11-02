import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentAuditLog``의 **Postgres 통합** 테스트. 실 audit_events row 생성·FK↔라벨 불변식 처리·best-effort(잘못된
/// 입력은 삼킴)를 검증한다. CI엔 DB가 없으므로 게이트 미충족 시 XCTSkip.
final class FluentAuditLogTests: XCTestCase {
    private func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            // audit_events 불변(append-only) 미들웨어(Configure와 동일) — 통합 경계에서 동일 강제.
            app.databases.middleware.use(ImmutableModelMiddleware<AuditEvent>(allowDelete: false), on: .psql)
            configureAuditLog(app, redactor: .init(secrets: ["audit-fixture-opaque-secret"]))
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            try await body(app)
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    func testAuditPayloadRedactsSecretsBeforePersistence() async throws {
        try await withDB { app in
            let log = FluentAuditLog(database: app.db)
            await log.record(AuditRecord(
                action: "swr_fixture_action", subject: "swr_fixture_subject",
                detail: "password=audit-fixture-opaque-secret",
                organizationLabel: "swr_fixture_org", actorLabel: "swr_fixture_actor",
                ip: "https://example.com/path?token=swr_fixture_ip", outcome: .failure))

            let persisted = try await AuditEvent.query(on: app.db).first()
            let event = try XCTUnwrap(persisted)
            XCTAssertEqual(event.outcome, .failure)
            for value in [event.action, event.subject, event.detail, event.organizationLabel, event.actorLabel, event.ip].compactMap({ $0 }) {
                XCTAssertFalse(value.contains("swr_fixture"))
                XCTAssertFalse(value.contains("audit-fixture-opaque-secret"))
                XCTAssertTrue(value.contains(LogRedactor.replacement))
            }
            XCTAssertNotNil(event.createdAt)
        }
    }

    func testDirectTransactionalAuditInsertRedactsSecretsAndPreservesSignerIdentity() async throws {
        try await withDB { app in
            let fingerprint = String(repeating: "a", count: 64)
            let tokenHash = String(repeating: "b", count: 64)
            try await app.db.transaction { tx in
                let event = try AuditEvent(action: "signing.certificate.created", subject: fingerprint,
                                          detail: "signer=\(fingerprint);tokenHash=\(tokenHash);name=audit-fixture-opaque-secret")
                try await event.create(on: tx)
            }
            let persisted = try await AuditEvent.query(on: app.db).first()
            let event = try XCTUnwrap(persisted)
            XCTAssertEqual(event.subject, fingerprint)
            XCTAssertTrue(event.detail?.contains("signer=\(fingerprint)") == true)
            XCTAssertFalse(event.detail?.contains(tokenHash) == true)
            XCTAssertFalse(event.detail?.contains("audit-fixture-opaque-secret") == true)
            XCTAssertEqual(event.action, "signing.certificate.created")
        }
    }

    func testRawSQLCannotUpdateOrDeleteAuditEvent() async throws {
        try await withDB { app in
            let event = try AuditEvent(action: "fixture.audit", subject: "original")
            try await event.create(on: app.db)
            let id = try event.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            do {
                try await sql.raw("UPDATE audit_events SET subject='mutated' WHERE id=\(bind: id)").run()
                XCTFail("SQL updates must preserve append-only audit records")
            } catch {}
            do {
                try await sql.raw("DELETE FROM audit_events WHERE id=\(bind: id)").run()
                XCTFail("SQL deletes must preserve append-only audit records")
            } catch {}
            do {
                try await sql.raw("TRUNCATE audit_events").run()
                XCTFail("TRUNCATE must preserve append-only audit records")
            } catch {}
            let persisted = try await AuditEvent.find(id, on: app.db)
            XCTAssertEqual(try XCTUnwrap(persisted).subject, "original")
        }
    }

    func testFluentCannotUpdateOrDeleteAuditEvent() async throws {
        try await withDB { app in
            let event = try AuditEvent(action: "fixture.audit", subject: "original")
            try await event.create(on: app.db)
            let id = try event.requireID()
            event.subject = "mutated"
            do {
                try await event.save(on: app.db)
                XCTFail("Fluent updates must preserve append-only audit records")
            } catch {}
            do {
                try await event.delete(on: app.db)
                XCTFail("Fluent deletes must preserve append-only audit records")
            } catch {}
            do {
                try await AuditEvent.query(on: app.db).filter(\.$id == id).set(\.$subject, to: "mutated").update()
                XCTFail("Fluent query updates must preserve append-only audit records")
            } catch {}
            do {
                try await AuditEvent.query(on: app.db).filter(\.$id == id).delete()
                XCTFail("Fluent query deletes must preserve append-only audit records")
            } catch {}
            let persisted = try await AuditEvent.find(id, on: app.db)
            XCTAssertEqual(try XCTUnwrap(persisted).subject, "original")
        }
    }

    func testOutcomeMigrationPreservesLegacyRowsAndOlderWriters() async throws {
        try await withDB { app in
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let migration = AddAuditEventOutcome()
            try await migration.revert(on: app.db)
            let id = UUID()
            try await sql.raw("INSERT INTO audit_events (id, action, subject, detail) VALUES (\(bind: id), 'legacy.audit', 'legacy', 'preserved')").run()
            struct Snapshot: Decodable { let snapshot: String }
            let before = try await sql.raw("SELECT to_jsonb(audit_events)::text AS snapshot FROM audit_events WHERE id=\(bind: id)").first(decoding: Snapshot.self)
            try await migration.prepare(on: app.db)
            let after = try await sql.raw("SELECT (to_jsonb(audit_events) - 'outcome')::text AS snapshot FROM audit_events WHERE id=\(bind: id)").first(decoding: Snapshot.self)
            XCTAssertEqual(try XCTUnwrap(before).snapshot, try XCTUnwrap(after).snapshot)
            let legacyRow = try await AuditEvent.find(id, on: app.db)
            let legacy = try XCTUnwrap(legacyRow)
            XCTAssertNil(legacy.outcomeRaw)
            XCTAssertEqual(legacy.outcome, .unknown)

            let olderWriterID = UUID()
            try await sql.raw("INSERT INTO audit_events (id, action, subject) VALUES (\(bind: olderWriterID), 'older.writer', 'legacy')").run()
            let olderWriterRow = try await AuditEvent.find(olderWriterID, on: app.db)
            let olderWriter = try XCTUnwrap(olderWriterRow)
            XCTAssertNil(olderWriter.outcomeRaw)
            XCTAssertEqual(olderWriter.outcome, .unknown)
            do {
                try await sql.raw("INSERT INTO audit_events (id, action, subject, outcome) VALUES (\(bind: UUID()), 'invalid.audit', 'invalid', 'untrusted-value')").run()
                XCTFail("Unknown result strings must be rejected at the database boundary")
            } catch {}
            do {
                try await sql.raw("UPDATE audit_events SET outcome='success' WHERE id=\(bind: id)").run()
                XCTFail("New outcome fields must remain append-only")
            } catch {}
            let unchanged = try await AuditEvent.find(id, on: app.db)
            XCTAssertEqual(unchanged?.outcome, .unknown)
        }
    }

    func testAllOutcomesRoundTripThroughAuditRecordAndStorage() async throws {
        try await withDB { app in
            let log = FluentAuditLog(database: app.db)
            for outcome in AuditOutcome.allCases {
                try await log.persist(AuditRecord(action: "fixture.outcome", subject: outcome.rawValue, outcome: outcome))
            }
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, AuditOutcome.allCases.count)
            for outcome in AuditOutcome.allCases {
                let event = try XCTUnwrap(events.first { $0.subject == outcome.rawValue })
                XCTAssertEqual(event.outcome, outcome)
                XCTAssertEqual(event.outcomeRaw, outcome.rawValue)
            }
        }
    }

    func testParentDeletionPreservesAuditLabelsAndContent() async throws {
        try await withDB { app in
            let user = User(email: "audit-parent@example.com", name: "Parent")
            try await user.create(on: app.db)
            let org = try Organization(name: "Audit", slug: "audit-parent")
            try await org.create(on: app.db)
            let event = try AuditEvent(organizationID: org.requireID(), organizationLabel: "audit-parent",
                                       actorID: user.requireID(), actorLabel: "audit-parent@example.com",
                                       action: "fixture.audit", subject: "original", detail: "preserved")
            try await event.create(on: app.db)
            let id = try event.requireID()
            try await user.delete(on: app.db)
            try await org.delete(on: app.db)
            let persisted = try await AuditEvent.find(id, on: app.db)
            let stored = try XCTUnwrap(persisted)
            XCTAssertNil(stored.$actor.id)
            XCTAssertNil(stored.$organization.id)
            XCTAssertEqual(stored.actorLabel, "audit-parent@example.com")
            XCTAssertEqual(stored.organizationLabel, "audit-parent")
            XCTAssertEqual(stored.subject, "original")
            XCTAssertEqual(stored.detail, "preserved")
        }
    }

    func testAuditEnforcementCanBeReappliedAfterUnloggedDDL() async throws {
        try await withDB { app in
            try await EnforceAuditEventImmutability().prepare(on: app.db)
            try await EnforceAuditEventImmutability().prepare(on: app.db)
            let log = FluentAuditLog(database: app.db)
            await log.record(AuditRecord(action: "fixture.retry", subject: "fixture"))
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 1)
            try await EnforceAuditEventImmutability().revert(on: app.db)
            try await EnforceAuditEventImmutability().revert(on: app.db)
        }
    }

    func testRecordPersistsAuditEventWithFKAndIP() async throws {
        try await withDB { app in
            let user = User(email: "ci@example.com", name: "CI")
            try await user.create(on: app.db)
            let org = try Organization(name: "Acme", slug: "acme")
            try await org.create(on: app.db)
            let log = FluentAuditLog(database: app.db)

            await log.record(AuditRecord(
                action: "package.publish.denied", subject: "acme/tool@1.0.0", detail: "http=403",
                organizationID: try org.requireID(), organizationLabel: "acme",
                actorUserID: try user.requireID(), actorLabel: "ci-token", ip: "203.0.113.9", outcome: .denied))

            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1)
            let event = try XCTUnwrap(events.first)
            XCTAssertEqual(event.action, "package.publish.denied")
            XCTAssertEqual(event.outcome, .denied)
            XCTAssertEqual(event.subject, "acme/tool@1.0.0")
            XCTAssertEqual(event.ip, "203.0.113.9")
            XCTAssertEqual(event.$actor.id, try user.requireID())
            XCTAssertEqual(event.$organization.id, try org.requireID())
        }
    }

    func testRecordWithoutLabelsDropsFKButPersists() async throws {
        try await withDB { app in
            let log = FluentAuditLog(database: app.db)
            // actorUserID는 주지만 라벨이 비어 있으면(익명/미인증) FK를 떨구고 라벨 없이 기록한다(불변식 위반 회피).
            await log.record(AuditRecord(
                action: "package.publish.denied", subject: "acme/tool@1.0.0",
                actorUserID: UUID(), actorLabel: nil, ip: "203.0.113.1"))

            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1, "라벨 없는 FK는 떨구되 감사 row는 남는다")
            XCTAssertNil(events.first?.$actor.id, "라벨 없으면 actor FK 미설정")
            XCTAssertEqual(events.first?.action, "package.publish.denied")
        }
    }

    func testRecordIsBestEffortOnInvalidInput() async throws {
        try await withDB { app in
            let log = FluentAuditLog(database: app.db)
            // 빈 action은 AuditEvent.init이 거부 → record는 삼키고(비throwing) row를 만들지 않는다.
            await log.record(AuditRecord(action: "", subject: "acme/tool@1.0.0"))
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 0, "잘못된 입력은 best-effort로 무시(예외 없음)")
        }
    }
}
