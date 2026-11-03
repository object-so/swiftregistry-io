import FluentKit
import Foundation
import SQLKit

public struct ObservationExpiryJob: ScheduledJob {
    public let name = "observation-expiry"
    public let interval: TimeInterval = 3600
    private let now: @Sendable () -> Date
    public init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }
    private struct Payload: Encodable { let event: String; let resourceID: UUID; let threshold: Int? }
    private func payload(_ event: ObservationEvent, _ id: UUID, threshold: Int? = nil) throws -> String {
        String(decoding: try JSONEncoder().encode(Payload(event: event.rawValue, resourceID: id, threshold: threshold)), as: UTF8.self)
    }
    public func run(_ db: any Database) async throws {
        let at = now()
        let day = String(Int(floor(at.timeIntervalSince1970 / 86400)))
        let tokens = try await Token.query(on: db).filter(\.$revokedAt == nil)
            .filter(\.$expiresAt > at).filter(\.$expiresAt <= at.addingTimeInterval(7 * 86400)).all()
        for token in tokens {
            guard let org = token.$organization.id else { continue }
            let id = try token.requireID()
            try await ObservationEvents.enqueue(org: org, event: .tokenExpiring, key: "\(id):\(day)",
                payload: payload(.tokenExpiring, id), on: db, at: at)
        }
        let certificates = try await SigningCertificateRecord.query(on: db).filter(\.$status == "active")
            .filter(\.$notAfter > at).filter(\.$notAfter <= at.addingTimeInterval(30 * 86400)).all()
        for certificate in certificates {
            let id = try certificate.requireID()
            try await ObservationEvents.enqueue(org: certificate.$organization.id, event: .certificateExpiring,
                key: "\(id):\(day)", payload: payload(.certificateExpiring, id), on: db, at: at)
        }
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.dateInterval(of: .month, for: at)!.start
        let end = calendar.date(byAdding: .month, value: 1, to: start)!
        struct Total: Decodable { let bytes: Int64 }
        for org in try await Organization.query(on: db).all() {
            let id = try org.requireID()
            let subscription = try await OrganizationSubscription.query(on: db).filter(\.$organization.$id == id).first()
            let tier = subscription?.effectiveTier(now: at) ?? .free
            guard let limit = tier.limits.transferBytes, limit > 0 else { continue }
            let bytes = try await sql.raw("""
                SELECT COALESCE(SUM(bytes), 0)::bigint AS bytes FROM transfer_records
                WHERE organization_id = \(bind: id) AND bucket_start >= \(bind: start) AND bucket_start < \(bind: end)
                """).first(decoding: Total.self)?.bytes ?? 0
            for threshold in [80, 100] where Double(bytes) / Double(limit) >= Double(threshold) / 100 {
                try await ObservationEvents.enqueue(org: id, event: .usageLimit,
                    key: "\(Int(start.timeIntervalSince1970)):\(threshold)", payload: payload(.usageLimit, id, threshold: threshold), on: db, at: at)
            }
        }
    }
}
