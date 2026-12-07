import Crypto
import FluentKit
import Foundation
import SQLKit

public enum ObservationEvent: String, Codable, CaseIterable, Sendable {
    case releasePublished = "release.published"
    case tokenExpiring = "token.expiring"
    case certificateExpiring = "certificate.expiring"
    case usageLimit = "usage.limit"
    case supplyChainPolicyAlert = "supply_chain.policy_alert"

    public func allowsEmail(for role: MembershipRole) -> Bool {
        self != .supplyChainPolicyAlert || role == .owner
    }
}

public enum WebhookSignature {
    /// Sign exact body bytes with the 32-byte key. Receivers base64-decode the once-disclosed secret.
    public static func header(body: Data, secret: Data) -> String {
        "sha256=" + HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: secret))
            .map { String(format: "%02x", $0) }.joined()
    }
}

public enum DeliveryPolicy {
    public static let maximumAttempts = 6
    public static func nextAttempt(after attempts: Int, at date: Date) -> Date {
        date.addingTimeInterval(60 * pow(2, Double(max(0, min(attempts - 1, 5)))))
    }
    public static func failed(_ delivery: WebhookDelivery, webhook: OrganizationWebhook, at date: Date) {
        webhook.failureCount += 1
        if webhook.failureCount >= 10 { webhook.enabled = false }
        delivery.status = delivery.attempts >= maximumAttempts ? "failed" : "pending"
        delivery.nextAttemptAt = nextAttempt(after: delivery.attempts, at: date)
    }
}

public enum ObservationEvents {
    /// Caller supplies the transaction. The event, webhook outbox and per-user mail outbox commit together.
    /// Unique dedup keys serialize retries without producing duplicate notifications.
    public static func enqueue(org: UUID, event: ObservationEvent, key: String, payload: String,
                               on db: any Database, at: Date = Date()) async throws {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let id = UUID()
        struct Inserted: Decodable { let id: UUID }
        guard try await sql.raw("""
            INSERT INTO notification_events (id, organization_id, event, dedup_key, payload, created_at)
            VALUES (\(bind: id), \(bind: org), \(bind: event.rawValue), \(bind: key), \(bind: payload), \(bind: at))
            ON CONFLICT (organization_id, event, dedup_key) DO NOTHING RETURNING id
            """).first(decoding: Inserted.self) != nil else { return }
        let hooks = try await OrganizationWebhook.query(on: db).filter(\.$organization.$id == org).filter(\.$enabled == true).all()
        for hook in hooks where hook.events.contains(event.rawValue) {
            let row = WebhookDelivery()
            row.$webhook.id = try hook.requireID(); row.event = event.rawValue; row.payload = payload
            row.status = "pending"; row.attempts = 0; row.nextAttemptAt = at
            try await row.create(on: db)
        }
        let members = try await Membership.query(on: db).filter(\.$organization.$id == org).all()
        for member in members where event.allowsEmail(for: member.role) {
            let preference = try await NotificationPreference.query(on: db).filter(\.$organization.$id == org)
                .filter(\.$user.$id == member.$user.id).filter(\.$event == event.rawValue).first()
            // Email is opt-in; missing preferences are off, matching the settings UI.
            guard preference?.email == true else { continue }
            let row = NotificationEmailDelivery()
            row.$event.id = id; row.$user.id = member.$user.id; row.status = "pending"
            row.attempts = 0; row.nextAttemptAt = at
            try await row.create(on: db)
        }
    }
}
