import Crypto
import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct AnalyticsDay: Content, Equatable { let date: String; let downloads: Int64; let bytes: Int64 }
struct AnalyticsTop: Content, Equatable { let scope: String; let name: String; let version: String; let downloads: Int64; let bytes: Int64 }
struct AnalyticsResponse: Content { let days: [AnalyticsDay]; let top: [AnalyticsTop] }
struct SecurityResponse: Content {
    struct Audit: Content { let id: UUID; let action: String; let subject: String; let createdAt: String? }
    struct TokenInfo: Content { let id: UUID; let name: String; let scopes: [String]; let expiresAt: String? }
    struct Finding: Content { let releaseID: UUID; let package: String; let version: String; let osvID: String; let summary: String; let severity: String; let fetchedAt: String? }
    struct Scan: Content { let releaseID: UUID; let status: String; let fetchedAt: String? }
    let audit: [Audit]
    let activeSessions: Int
    let tokens: [TokenInfo]
    let releaseCount: Int
    let unsignedReleaseCount: Int
    let unsignedReleaseRatio: Double
    let vulnerabilities: [Finding]
    let scans: [Scan]
}
struct WebhookView: Content {
    let id: UUID; let url: String; let events: [String]; let enabled: Bool; let failureCount: Int
    let secret: String?
    init(_ hook: OrganizationWebhook, secret: String? = nil) throws {
        id = try hook.requireID(); url = hook.url; events = hook.events; enabled = hook.enabled
        failureCount = hook.failureCount; self.secret = secret
    }
}
struct WebhookInput: Content { let url: String; let events: [String]; let enabled: Bool? }
struct NotificationSetting: Content, Equatable { let event: String; let email: Bool }
struct NotificationInput: Content { let preferences: [NotificationSetting] }
struct DeliveryView: Content {
    let id: UUID; let event: String; let status: String; let attempts: Int; let nextAttemptAt: String?; let responseCode: Int?
}

struct ObservationStore: Sendable {
    let database: any Database
    var now: @Sendable () -> Date = { Date() }

    @discardableResult
    func authorize(org: UUID, caller: UUID, owner: Bool, on db: any Database) async throws -> MembershipRole {
        let membership = try await Membership.query(on: db).filter(\.$organization.$id == org).filter(\.$user.$id == caller).first()
        guard let membership, !owner || membership.role == .owner else { throw OrgStoreError.notFound }
        return membership.role
    }
    func analytics(org: UUID, caller: UUID, days: Int) async throws -> AnalyticsResponse {
        try await authorize(org: org, caller: caller, owner: false, on: database)
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now()))!
        let start = calendar.date(byAdding: .day, value: -days, to: end)!
        let daily = try await sql.raw("""
            SELECT to_char(bucket_start AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS date,
                   COUNT(*)::bigint AS downloads, COALESCE(SUM(bytes), 0)::bigint AS bytes
            FROM transfer_records WHERE organization_id = \(bind: org)
              AND bucket_start >= \(bind: start) AND bucket_start < \(bind: end)
            GROUP BY 1 ORDER BY 1
            """).all(decoding: AnalyticsDay.self)
        let top = try await sql.raw("""
            SELECT s.name AS scope, p.name, r.version, COUNT(*)::bigint AS downloads,
                   COALESCE(SUM(t.bytes), 0)::bigint AS bytes
            FROM transfer_records t JOIN artifacts a ON a.id = t.artifact_id JOIN releases r ON r.id = a.release_id
            JOIN packages p ON p.id = r.package_id JOIN scopes s ON s.id = p.scope_id
            WHERE t.organization_id = \(bind: org) AND s.organization_id = \(bind: org)
              AND t.bucket_start >= \(bind: start) AND t.bucket_start < \(bind: end)
            GROUP BY s.name, p.name, r.version ORDER BY downloads DESC, bytes DESC, s.name, p.name, r.version LIMIT 10
            """).all(decoding: AnalyticsTop.self)
        let indexed = Dictionary(uniqueKeysWithValues: daily.map { ($0.date, $0) })
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone; formatter.dateFormat = "yyyy-MM-dd"
        let filled = (0..<days).map { offset -> AnalyticsDay in
            let date = formatter.string(from: calendar.date(byAdding: .day, value: offset, to: start)!)
            return indexed[date] ?? AnalyticsDay(date: date, downloads: 0, bytes: 0)
        }
        return AnalyticsResponse(days: filled, top: top)
    }
    func security(org: UUID, caller: UUID) async throws -> SecurityResponse {
        try await authorize(org: org, caller: caller, owner: true, on: database)
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let audit = try await AuditEvent.query(on: database).filter(\.$organization.$id == org)
            .sort(\.$createdAt, .descending).sort(\.$id).range(0..<20).all()
        let tokens = try await Token.query(on: database).filter(\.$organization.$id == org).filter(\.$revokedAt == nil).sort(\.$name).all()
        struct Count: Decodable { let count: Int }
        let sessions = try await sql.raw("""
            SELECT COUNT(*)::integer AS count FROM sessions s WHERE s.revoked_at IS NULL AND s.expires_at > \(bind: now())
              AND EXISTS (SELECT 1 FROM memberships m WHERE m.organization_id = \(bind: org) AND m.user_id = s.user_id)
            """).first(decoding: Count.self)?.count ?? 0
        let releases = try await sql.raw("""
            SELECT COUNT(*)::integer AS count FROM releases r JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: org)
            """).first(decoding: Count.self)?.count ?? 0
        let unsigned = try await sql.raw("""
            SELECT COUNT(*)::integer AS count FROM releases r JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: org)
            AND NOT EXISTS (SELECT 1 FROM release_signatures sig WHERE sig.release_id = r.id)
            """).first(decoding: Count.self)?.count ?? 0
        struct Finding: Decodable { let release_id: UUID; let package: String; let version: String; let osv_id: String; let summary: String; let severity: String; let fetched_at: Date }
        let findings = try await sql.raw("""
            SELECT v.release_id, s.name || '.' || p.name AS package, r.version, v.osv_id, v.summary, v.severity, v.fetched_at
            FROM vulnerability_findings v JOIN releases r ON r.id = v.release_id JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: org) ORDER BY v.fetched_at DESC, v.osv_id
            """).all(decoding: Finding.self)
        struct Scan: Decodable { let release_id: UUID; let status: String; let fetched_at: Date? }
        let scans = try await sql.raw("""
            SELECT r.id AS release_id, COALESCE(st.status, 'not_scanned') AS status, st.fetched_at FROM releases r
            JOIN packages p ON p.id = r.package_id JOIN scopes s ON s.id = p.scope_id
            LEFT JOIN release_scan_statuses st ON st.release_id = r.id WHERE s.organization_id = \(bind: org) ORDER BY r.id
            """).all(decoding: Scan.self)
        return try SecurityResponse(audit: audit.map { .init(id: try $0.requireID(), action: $0.action, subject: $0.subject, createdAt: TokenController.iso8601($0.createdAt)) },
            activeSessions: sessions, tokens: tokens.map { .init(id: try $0.requireID(), name: $0.name, scopes: $0.scopes.map(\.rawValue), expiresAt: TokenController.iso8601($0.expiresAt)) },
            releaseCount: releases, unsignedReleaseCount: unsigned, unsignedReleaseRatio: releases == 0 ? 0 : Double(unsigned) / Double(releases),
            vulnerabilities: findings.map { .init(releaseID: $0.release_id, package: $0.package, version: $0.version, osvID: $0.osv_id, summary: $0.summary, severity: $0.severity, fetchedAt: TokenController.iso8601($0.fetched_at)) },
            scans: scans.map { .init(releaseID: $0.release_id, status: $0.status, fetchedAt: TokenController.iso8601($0.fetched_at)) })
    }
    func preferences(org: UUID, caller: UUID) async throws -> [NotificationSetting] {
        let role = try await authorize(org: org, caller: caller, owner: false, on: database)
        let saved = try await NotificationPreference.query(on: database).filter(\.$organization.$id == org).filter(\.$user.$id == caller).all()
        return ObservationEvent.allCases.filter { $0.allowsEmail(for: role) }.map { event in .init(event: event.rawValue, email: saved.first { $0.event == event.rawValue }?.email ?? false) }
    }
    func setPreferences(org: UUID, caller: UUID, values: [NotificationSetting]) async throws -> [NotificationSetting] {
        guard values.count <= ObservationEvent.allCases.count, Set(values.map(\.event)).count == values.count,
              values.allSatisfy({ ObservationEvent(rawValue: $0.event) != nil }) else { throw ObservationInputError.invalid }
        try await database.transaction { tx in
            let role = try await authorize(org: org, caller: caller, owner: false, on: tx)
            guard values.allSatisfy({ ObservationEvent(rawValue: $0.event)?.allowsEmail(for: role) == true })
            else { throw OrgStoreError.notFound }
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            for value in values {
                try await sql.raw("""
                    INSERT INTO notification_preferences (id, user_id, organization_id, event, email)
                    VALUES (\(bind: UUID()), \(bind: caller), \(bind: org), \(bind: value.event), \(bind: value.email))
                    ON CONFLICT (user_id, organization_id, event) DO UPDATE SET email = EXCLUDED.email
                    """).run()
            }
        }
        return try await preferences(org: org, caller: caller)
    }
    func hooks(org: UUID, caller: UUID) async throws -> [WebhookView] {
        try await authorize(org: org, caller: caller, owner: true, on: database)
        return try await OrganizationWebhook.query(on: database).filter(\.$organization.$id == org).sort(\.$id).all().map { try WebhookView($0) }
    }
    func saveHook(org: UUID, caller: UUID, id: UUID?, input: WebhookInput, tokens: TokenHasher) async throws -> WebhookView {
        guard HTTPWebhookSender.validURL(input.url), !input.events.isEmpty, input.events.count <= ObservationEvent.allCases.count,
              Set(input.events).count == input.events.count, input.events.allSatisfy({ ObservationEvent(rawValue: $0) != nil }) else { throw ObservationInputError.invalid }
        return try await database.transaction { tx in
            _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller)
            let hook: OrganizationWebhook
            var plaintext: String?
            if let id {
                guard let existing = try await OrganizationWebhook.query(on: tx).filter(\.$id == id).filter(\.$organization.$id == org).first() else { throw OrgStoreError.notFound }
                hook = existing
                if !hook.enabled && input.enabled == true { hook.failureCount = 0 }
            } else {
                guard try await OrganizationWebhook.query(on: tx).filter(\.$organization.$id == org).count() < 20 else { throw ObservationInputError.limit }
                hook = OrganizationWebhook(); hook.id = UUID(); hook.$organization.id = org
                let secret = TOTP.newSecret()
                plaintext = secret.base64EncodedString()
                hook.encryptedSecret = try tokens.sealWebhook(secret, webhookID: hook.requireID())
                hook.failureCount = 0
            }
            hook.url = input.url; hook.events = input.events
            hook.enabled = input.enabled ?? (id == nil ? true : hook.enabled)
            try await hook.save(on: tx)
            return try WebhookView(hook, secret: plaintext)
        }
    }
    func removeHook(org: UUID, caller: UUID, id: UUID) async throws {
        try await database.transaction { tx in
            _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let hook = try await OrganizationWebhook.query(on: tx).filter(\.$id == id).filter(\.$organization.$id == org).first() else { throw OrgStoreError.notFound }
            try await hook.delete(on: tx)
        }
    }
    func testHook(org: UUID, caller: UUID, id: UUID) async throws {
        try await database.transaction { tx in
            _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let hook = try await OrganizationWebhook.query(on: tx).filter(\.$id == id).filter(\.$organization.$id == org).first(), hook.enabled else { throw OrgStoreError.notFound }
            let delivery = WebhookDelivery()
            delivery.$webhook.id = id; delivery.event = ObservationEvent.releasePublished.rawValue
            delivery.payload = "{\"event\":\"release.published\",\"test\":true}"
            delivery.attempts = 0; delivery.status = "pending"; delivery.nextAttemptAt = now()
            try await delivery.create(on: tx)
        }
    }
    func deliveries(org: UUID, caller: UUID, id: UUID) async throws -> [DeliveryView] {
        try await authorize(org: org, caller: caller, owner: true, on: database)
        guard try await OrganizationWebhook.query(on: database).filter(\.$id == id).filter(\.$organization.$id == org).first() != nil else { throw OrgStoreError.notFound }
        return try await WebhookDelivery.query(on: database).filter(\.$webhook.$id == id).sort(\.$nextAttemptAt, .descending).range(0..<20).all().map {
            try DeliveryView(id: $0.requireID(), event: $0.event, status: $0.status, attempts: $0.attempts,
                nextAttemptAt: TokenController.iso8601($0.nextAttemptAt), responseCode: $0.responseCode)
        }
    }
}
enum ObservationInputError: Error { case invalid, limit }
