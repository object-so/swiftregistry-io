import AsyncHTTPClient
import Fluent
import Foundation
import NIOCore
import RegistryCore
import SQLKit
import Vapor

protocol WebhookSending: Sendable {
    func send(url: String, event: String, body: Data, secret: Data, deliveryID: UUID) async throws -> Int
}

struct HTTPWebhookSender: WebhookSending {
    let resolve: @Sendable (String, NIODeadline) async throws -> [String]
    let request: @Sendable (String, String, String, String, Data, Data, UUID, NIODeadline) async throws -> Int
    var noOutbound = false

    static func validURL(_ value: String) -> Bool {
        guard value.utf8.count <= 2048, value.utf8.allSatisfy({ $0 >= 33 && $0 < 127 }),
              let parts = URLComponents(string: value), parts.scheme == "https", let host = parts.host,
              !host.isEmpty, parts.user == nil, parts.password == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443), !value.hasSuffix(":"),
              JFrogIntegration.isPublicHost(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else { return false }
        return true
    }
    func send(url: String, event: String, body: Data, secret: Data, deliveryID: UUID) async throws -> Int {
        guard !noOutbound, Self.validURL(url), let rawHost = URL(string: url)?.host,
              ObservationEvent(rawValue: event) != nil else { throw WebhookError.blocked }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let deadline = NIODeadline.now() + .seconds(5)
        let addresses = try await resolve(host, deadline)
        guard !addresses.isEmpty, addresses.allSatisfy(JFrogConnectionProbe.isPublicAddress) else { throw WebhookError.blocked }
        // All resolved IPs must be public. Pin the actual socket's DNS lookup to this numeric IP;
        // keep the original host for TLS SNI/certificate validation. No proxy may bypass this pin.
        return try await request(url, host, addresses[0], event, body, secret, deliveryID, deadline)
    }
    static func live(_ app: Application) -> Self {
        Self(resolve: JFrogConnectionProbe.live(app).resolve, request: { url, host, address, event, body, secret, id, deadline in
            guard JFrogConnectionProbe.isPublicAddress(address) else { throw WebhookError.blocked }
            var config = try JFrogConnectionProbe.connectionConfiguration(host: host, address: address, proxyURL: nil)
            config.timeout = .init(connect: .seconds(5), read: .seconds(5))
            let client = HTTPClient(configuration: config)
            do {
                var request = HTTPClientRequest(url: url)
                request.method = .POST
                request.headers.add(name: "Content-Type", value: "application/json")
                request.headers.add(name: "X-SwiftRegistry-Signature", value: WebhookSignature.header(body: body, secret: secret))
                request.headers.add(name: "X-SwiftRegistry-Event", value: event)
                request.headers.add(name: "X-SwiftRegistry-Delivery", value: id.uuidString.lowercased())
                request.body = .bytes(body)
                let response = try await client.execute(request, deadline: deadline)
                let status = Int(response.status.code)
                // Bound response consumption; bodies are never stored or logged.
                _ = try await response.body.collect(upTo: 65_536)
                try await client.shutdown()
                return status
            } catch {
                try? await client.shutdown()
                throw WebhookError.unavailable
            }
        }, noOutbound: OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND")))
    }
}
enum WebhookError: Error { case blocked, unavailable }

struct WebhookDeliveryJob: LeasedScheduledJob {
    let name = "webhook-delivery"
    let interval: TimeInterval = 60
    let sender: any WebhookSending
    let tokens: TokenHasher
    var now: @Sendable () -> Date = { Date() }

    private struct Dispatch: Sendable {
        let hookID: UUID
        let url: String
        let encryptedSecret: Data
        let event: String
        let body: Data
        let attempt: Int
    }

    func runOutsideTransaction(_ lease: ScheduledJobLease) async throws {
        let at = now()
        let ids = try await WebhookDelivery.query(on: lease.database).filter(\.$status == "pending")
            .filter(\.$nextAttemptAt <= at).sort(\.$nextAttemptAt).range(0..<100).all().map { try $0.requireID() }
        for id in ids {
            let dispatch: Dispatch? = try await lease.transaction { db in
                guard let delivery = try await WebhookDelivery.find(id, on: db), delivery.status == "pending",
                      delivery.nextAttemptAt <= at else { return nil }
                let hookID = delivery.$webhook.id
                guard let hook = try await Self.lockHook(hookID, on: db), hook.enabled,
                      hook.events.contains(delivery.event), delivery.attempts < DeliveryPolicy.maximumAttempts else {
                    delivery.status = "failed"
                    try await delivery.update(on: db)
                    return nil
                }
                delivery.attempts += 1
                delivery.nextAttemptAt = DeliveryPolicy.nextAttempt(after: delivery.attempts, at: at)
                try await delivery.update(on: db)
                return Dispatch(hookID: hookID, url: hook.url, encryptedSecret: hook.encryptedSecret,
                                event: delivery.event, body: Data(delivery.payload.utf8), attempt: delivery.attempts)
            }
            guard let dispatch else { continue }
            var responseCode: Int?
            do {
                let secret = try tokens.openWebhook(dispatch.encryptedSecret, webhookID: dispatch.hookID)
                responseCode = try await sender.send(url: dispatch.url, event: dispatch.event, body: dispatch.body,
                                                     secret: secret, deliveryID: id)
            } catch is CancellationError { throw CancellationError() }
            catch { /* Fixed status only; never log secret/URL/provider errors. */ }
            let status = responseCode
            try await lease.transaction { db in
                guard let delivery = try await WebhookDelivery.find(id, on: db), delivery.status == "pending",
                      delivery.attempts == dispatch.attempt else { return }
                delivery.responseCode = status
                let hook = try await Self.lockHook(dispatch.hookID, on: db)
                let unchanged = hook?.enabled == true && hook?.url == dispatch.url
                    && hook?.encryptedSecret == dispatch.encryptedSecret && hook?.events.contains(dispatch.event) == true
                if let status, (200..<300).contains(status) {
                    delivery.status = "delivered"
                    if let hook, unchanged {
                        hook.failureCount = 0
                        try await hook.update(on: db)
                    }
                } else if let hook, unchanged {
                    DeliveryPolicy.failed(delivery, webhook: hook, at: at)
                    try await hook.update(on: db)
                } else if delivery.attempts >= DeliveryPolicy.maximumAttempts {
                    delivery.status = "failed"
                }
                try await delivery.update(on: db)
            }
        }
    }

    private static func lockHook(_ id: UUID, on db: any Database) async throws -> OrganizationWebhook? {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("SELECT id FROM organization_webhooks WHERE id = \(bind: id) FOR UPDATE").run()
        return try await OrganizationWebhook.find(id, on: db)
    }
}

struct NotificationEmailJob: LeasedScheduledJob {
    let name = "notification-email"
    let interval: TimeInterval = 60
    let sender: any MailSending
    var now: @Sendable () -> Date = { Date() }

    private struct Dispatch: Sendable {
        let recipient: String
        let subject: String
        let payload: String
        let attempt: Int
    }

    func runOutsideTransaction(_ lease: ScheduledJobLease) async throws {
        let at = now()
        let ids = try await NotificationEmailDelivery.query(on: lease.database).filter(\.$status == "pending")
            .filter(\.$nextAttemptAt <= at).sort(\.$nextAttemptAt).range(0..<100).all().map { try $0.requireID() }
        for id in ids {
            let dispatch: Dispatch? = try await lease.transaction { db in
                guard let delivery = try await NotificationEmailDelivery.find(id, on: db), delivery.status == "pending",
                      delivery.nextAttemptAt <= at else { return nil }
                guard delivery.attempts < DeliveryPolicy.maximumAttempts else {
                    delivery.status = "failed"
                    try await delivery.update(on: db)
                    return nil
                }
                guard let event = try await NotificationEvent.find(delivery.$event.id, on: db),
                      let user = try await User.find(delivery.$user.id, on: db),
                      let member = try await Membership.query(on: db).filter(\.$organization.$id == event.$organization.id)
                        .filter(\.$user.$id == delivery.$user.id).first(),
                      ObservationEvent(rawValue: event.event)?.allowsEmail(for: member.role) != false,
                      try await NotificationPreference.query(on: db).filter(\.$organization.$id == event.$organization.id)
                        .filter(\.$user.$id == delivery.$user.id).filter(\.$event == event.event).first()?.email == true else {
                    delivery.status = "suppressed"
                    try await delivery.update(on: db)
                    return nil
                }
                delivery.attempts += 1
                delivery.nextAttemptAt = DeliveryPolicy.nextAttempt(after: delivery.attempts, at: at)
                try await delivery.update(on: db)
                return Dispatch(recipient: user.email, subject: "[Swift Registry] " + event.event,
                                payload: event.payload, attempt: delivery.attempts)
            }
            guard let dispatch else { continue }
            let delivered: Bool
            do {
                try await sender.send(to: dispatch.recipient, subject: dispatch.subject, text: dispatch.payload)
                delivered = true
            } catch is CancellationError { throw CancellationError() }
            catch { delivered = false }
            try await lease.transaction { db in
                guard let delivery = try await NotificationEmailDelivery.find(id, on: db),
                      delivery.status == "pending", delivery.attempts == dispatch.attempt else { return }
                if delivered {
                    delivery.status = "delivered"
                } else if delivery.attempts >= DeliveryPolicy.maximumAttempts {
                    delivery.status = "failed"
                }
                try await delivery.update(on: db)
            }
        }
    }
}

/// Worker wiring shares the existing mail provider and token pepper; no new secrets or dependencies.
public func observationJobs(_ app: Application) throws -> [any ScheduledJob] {
    var jobs: [any ScheduledJob] = [ObservationExpiryJob()]
    if OSVScanJob.enabled({ Environment.get($0) }), !OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND")) {
        jobs.append(OSVScanJob(client: HTTPOSVClient()))
    }
    let candidateScanner: HTTPOSVClient? = Environment.get("SUPPLY_CHAIN_OSV_SCAN_ENABLED") == "true"
        && !OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND")) ? HTTPOSVClient() : nil
    let offline = try SignedCandidateAdvisoryScanner.configured(snapshotPath: Environment.get("SUPPLY_CHAIN_OSV_SNAPSHOT_FILE"),
        keyPath: Environment.get("SUPPLY_CHAIN_OSV_SNAPSHOT_PUBLIC_KEY_FILE"))
    jobs.append(CandidateSupplyChainScanJob(scanner: candidateScanner, offline: offline))
    // This reads configured environment through the existing loader only when the worker starts.
    if let pepper = try secretEnv("TOKEN_HASH_PEPPER"), !pepper.isEmpty {
        jobs.append(WebhookDeliveryJob(sender: HTTPWebhookSender.live(app), tokens: try TokenHasher(pepper: pepper)))
    }
    let settings = try MailSettings.resolved { Environment.get($0) }
    if let sender = try makeMailSender(app, settings: settings) { jobs.append(NotificationEmailJob(sender: sender)) }
    return jobs
}
