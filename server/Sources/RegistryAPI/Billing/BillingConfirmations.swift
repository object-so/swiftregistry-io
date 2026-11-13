import Crypto
import Fluent
import Foundation
import RegistryCore
import Vapor

struct BillingConfirmationInput: Codable, Sendable {
    let organizationName: String
    let environment: String
    let credentialID: String
    let customerKey: String
    let subscriptionState: String
    let purpose: String
    let start: Date
    let end: Date
    var invoiceID: UUID? = nil
    var invoiceAmountWon: Int? = nil
    var invoiceState: String? = nil
    var invoiceRevision: Int? = nil
    var firstUsageAt: Date? = nil
    var lastUsageAt: Date? = nil
    var usageTransferBytes: Int64? = nil
    var amountWon: Int { purpose == "usage" ? invoiceAmountWon ?? 0 : purpose == "resume" ? 0 : 9900 }
}

enum BillingConfirmations {
    struct Confirm: Content { let confirmationID: UUID }
    struct Progress: Content { let confirmationID: UUID; let state: String }
    struct Review: Content {
        let confirmationID: UUID
        let organizationID: UUID
        let organizationName: String
        let tier: String
        let purpose: String
        let amountWon: Int
        let currentPeriodStart: Date
        let currentPeriodEnd: Date
        let paymentMethod: String
        let expiresAt: Date
        let invoiceID: UUID?
        let invoiceRevision: Int?
        let firstUsageAt: Date?
        let lastUsageAt: Date?
        let usageTransferBytes: Int64?
    }

    static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func state(_ row: OrganizationSubscription) throws -> String {
        struct State: Encodable {
            let tier: PlanTier
            let status: SubscriptionStatus
            let environment: String
            let customer: String
            let key: String?
            let usageAuthorizationID: UUID?
            let usageAuthorizedAt: Date?
            let start: Date
            let end: Date
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return hash(String(decoding: try encoder.encode(State(tier: row.tier, status: row.status,
            environment: row.environment, customer: row.customerKey, key: row.billingKey.map(hash),
            usageAuthorizationID: row.usageAuthorizationID, usageAuthorizedAt: row.usageAuthorizedAt,
            start: row.currentPeriodStart, end: row.currentPeriodEnd)), as: UTF8.self))
    }

    static func owner(_ req: Request, on db: any Database) async throws -> UUID {
        let org = try await BillingController.owner(req, on: db)
        try await BillingController.lock(org, on: db)
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(db, org: org, caller: OrgController.actor(req).userID) }
        catch OrgStoreError.notFound { throw Abort(.notFound) }
        return org
    }

    static func input(_ row: BillingConfirmation) throws -> BillingConfirmationInput {
        try JSONDecoder().decode(BillingConfirmationInput.self, from: Data(row.inputJSON.utf8))
    }

    static func review(_ row: BillingConfirmation) throws -> Review {
        let value = try input(row)
        guard row.state == "ready", row.expiresAt > Date(), let method = row.paymentMethod,
              maskedMethod(method) else { throw Abort(.conflict) }
        guard value.purpose != "usage" || (value.invoiceRevision ?? 0) > 0 else { throw Abort(.conflict) }
        return try Review(confirmationID: row.requireID(), organizationID: row.organizationID,
            organizationName: value.organizationName, tier: "pro", purpose: value.purpose, amountWon: value.amountWon,
            currentPeriodStart: value.start, currentPeriodEnd: value.end,
            paymentMethod: method, expiresAt: row.expiresAt, invoiceID: value.invoiceID,
            invoiceRevision: value.invoiceRevision, firstUsageAt: value.firstUsageAt,
            lastUsageAt: value.lastUsageAt, usageTransferBytes: value.usageTransferBytes)
    }

    static func maskedMethod(_ value: String) -> Bool {
        let prefix = "CARD •••• "
        return value.hasPrefix(prefix) && value.count == prefix.count + 4 &&
            value.suffix(4).allSatisfy { $0.isASCII && ($0.isNumber || $0 == "*") }
    }

    static func authorize(_ req: Request, body: BillingController.Authorization, invoiceID: UUID? = nil) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let db = try BillingController.database(req)
        let actor = try OrgController.actor(req).userID
        let registration = hash(client.environment + ":" + body.customerKey + ":" + body.authKey + (invoiceID.map { ":invoice:" + $0.uuidString } ?? ""))
        let row = try await db.transaction { tx in
            let org = try await owner(req, on: tx)
            guard let subscription = try await BillingController.subscription(org, on: tx),
                  let organization = try await Organization.find(org, on: tx) else { throw Abort(.notFound) }
            guard subscription.customerKey == body.customerKey else { throw Abort(.forbidden) }
            guard subscription.environment == client.environment else { throw Abort(.conflict, reason: "billing.error.environment") }
            let invoice: BillingUsageInvoice?
            if let invoiceID { invoice = try await BillingInvoices.unpaid(invoiceID, org: org, environment: client.environment, on: tx) }
            else { invoice = nil }
            let invoiceState = try invoice.map { try BillingInvoices.fingerprint($0) }
            guard try await BillingConfirmation.query(on: tx).filter(\.$organizationID == org)
                .filter(\.$state ~~ ["processing", "cleanup"]).first() == nil else { throw Abort(.conflict) }
            let pending = try await BillingPaymentAttempt.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$reconciliationPending == true).filter(\.$requestJSON != nil).all()
            for attempt in pending {
                // An old usage lookup does not authorize or change a new subscription.
                guard invoiceID == nil, try BillingReconciliation.request(attempt).invoiceID != nil else {
                    throw Abort(.conflict)
                }
            }
            if let existing = try await BillingConfirmation.query(on: tx)
                .filter(\.$organizationID == org).filter(\.$actorID == actor)
                .filter(\.$registrationHash == registration).first() {
                let expected = try input(existing)
                guard existing.expiresAt > Date(), expected.credentialID == client.credentialID,
                      expected.invoiceID == invoiceID, expected.invoiceState == invoiceState, try state(subscription) == expected.subscriptionState,
                      organization.name == expected.organizationName else { throw Abort(.conflict) }
                return existing
            }
            let now = Date()
            if invoice == nil {
                guard subscription.tier != .enterprise,
                      !(subscription.tier == .pro && subscription.status == .active && subscription.currentPeriodEnd > now) else { throw Abort(.conflict) }
            }
            let resume = subscription.status == .canceled && subscription.tier == .pro && subscription.currentPeriodEnd > now
            let start = invoice?.periodStart ?? (resume ? subscription.currentPeriodStart : now)
            let end = invoice?.periodEnd ?? (resume ? subscription.currentPeriodEnd : BillingController.calendar.date(byAdding: .month, value: 1, to: start)!)
            let summary: BillingInvoiceView?
            if let invoice {
                summary = try await BillingInvoices.views([invoice], pending: [], subscription: subscription, on: tx).first
            } else { summary = nil }
            let value = BillingConfirmationInput(organizationName: organization.name, environment: client.environment,
                credentialID: client.credentialID,
                customerKey: subscription.customerKey, subscriptionState: try state(subscription),
                purpose: invoice == nil ? (resume ? "resume" : "start") : "usage", start: start, end: end,
                invoiceID: invoiceID, invoiceAmountWon: invoice?.amountWon, invoiceState: invoiceState,
                invoiceRevision: invoice?.revision, firstUsageAt: summary?.firstUsageAt,
                lastUsageAt: summary?.lastUsageAt, usageTransferBytes: summary?.usageTransferBytes)
            let row = BillingConfirmation()
            row.organizationID = org; row.actorID = actor; row.registrationHash = registration
            row.inputJSON = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            row.authKey = try client.cipher.encrypt(body.authKey)
            row.state = "issuing"; row.createdAt = now; row.expiresAt = now.addingTimeInterval(300)
            try await row.create(on: tx)
            return row
        }
        if row.state == "ready" { return try BillingController.response(review(row)) }
        guard row.state == "issuing", row.expiresAt > Date() else { throw Abort(.conflict) }
        let value = try input(row)
        let issued: TossBillingKey
        do {
            issued = try await issue(row, client: client)
        } catch { throw Abort(.badGateway, reason: (error as? TossError)?.messageKey ?? "billing.error.unavailable") }
        let encrypted = try client.cipher.encrypt(issued.billingKey)
        let finished = try await db.transaction { tx in
            try await BillingController.lock(row.organizationID, on: tx)
            guard let current = try await BillingConfirmation.find(row.id, on: tx) else { throw Abort(.gone) }
            let issuing = current.state == "issuing"
            guard issuing || (current.state == "cleanup" && current.billingKey == nil && current.authKey != nil) else { return current }
            current.authKey = nil; current.billingKey = encrypted; current.paymentMethod = issued.cardSummary
            current.merchantID = issued.merchantID
            current.state = "cleanup"
            do {
                _ = try await owner(req, on: tx)
                if issuing, let subscription = try await BillingController.subscription(current.organizationID, on: tx),
                   let organization = try await Organization.find(current.organizationID, on: tx),
                   current.expiresAt > Date(), try state(subscription) == value.subscriptionState,
                   organization.name == value.organizationName,
                   maskedMethod(issued.cardSummary) {
                    if let id = value.invoiceID {
                        let latest = try await BillingInvoices.unpaid(id, org: current.organizationID, environment: client.environment, on: tx)
                        if try BillingInvoices.fingerprint(latest) == value.invoiceState { current.state = "ready" }
                    } else { current.state = "ready" }
                }
            } catch let error as Abort where [.notFound, .conflict].contains(error.status) { /* Preserve issued keys for cleanup after context changes. */ }
            try await current.update(on: tx)
            return current
        }
        if finished.state == "cleanup" {
            try await cleanup(finished, database: db, client: client)
            throw Abort(.conflict)
        }
        return try BillingController.response(review(finished))
    }

    /// Call under the organization lock and save the subscription in the same transaction.
    static func detachKey(_ subscription: OrganizationSubscription, client: any TossClient, on db: any Database,
                          at: Date = Date()) async throws -> UUID? {
        subscription.usageAuthorizationID = nil; subscription.usageAuthorizedAt = nil
        guard let key = subscription.billingKey else { return nil }
        let org = subscription.$organization.id
        let credential = subscription.credentialID ?? (subscription.environment == client.environment ? client.credentialID : "")
        let plain = try? client.cipher.decrypt(key)
        let pending = try await BillingConfirmation.query(on: db).filter(\.$organizationID == org).filter(\.$state == "cleanup").all()
        for row in pending {
            let prior = try input(row)
            guard prior.environment == subscription.environment, prior.credentialID == credential, let candidate = row.billingKey else { continue }
            if candidate == key || (plain != nil && (try? client.cipher.decrypt(candidate)) == plain) {
                subscription.billingKey = nil
                return try row.requireID()
            }
        }
        let organization = try await Organization.find(org, on: db)
        let value = BillingConfirmationInput(organizationName: organization?.name ?? "", environment: subscription.environment,
            credentialID: credential, customerKey: subscription.customerKey, subscriptionState: try state(subscription),
            purpose: "key-cleanup", start: subscription.currentPeriodStart, end: subscription.currentPeriodEnd)
        let row = BillingConfirmation()
        row.organizationID = org; row.actorID = nil
        row.registrationHash = hash("key-cleanup:" + subscription.environment + ":" + credential + ":" + (plain ?? key))
        row.inputJSON = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        row.billingKey = key; row.merchantID = subscription.merchantID
        row.state = "cleanup"; row.createdAt = at; row.expiresAt = at
        try await row.create(on: db)
        subscription.billingKey = nil
        return try row.requireID()
    }

    static func revokeDrafts(org: UUID, environment: String, on db: any Database) async throws {
        let drafts = try await BillingConfirmation.query(on: db).filter(\.$organizationID == org)
            .filter(\.$state ~~ ["issuing", "ready", "processing"]).all()
        for row in drafts where try input(row).environment == environment {
            if row.state == "processing", try input(row).invoiceID == nil { continue }
            row.state = "cleanup"
            try await row.update(on: db)
        }
    }

    static func cleanup(_ row: BillingConfirmation, database: any Database, client: any TossClient, at: Date = Date()) async throws {
        guard row.state == "cleanup", let key = row.billingKey else { return }
        let value = try input(row)
        guard value.environment == client.environment, value.credentialID == client.credentialID else { throw Abort(.conflict) }
        let deletion = try await database.transaction { tx -> (plain: String, encrypted: String)? in
            try await BillingController.lock(row.organizationID, on: tx)
            guard let current = try await BillingConfirmation.find(row.id, on: tx),
                  current.state == "cleanup", current.billingKey == key else { return nil }
            let plain = try client.cipher.decrypt(key)
            var referenced = false
            if let subscription = try await BillingController.subscription(row.organizationID, on: tx),
               subscription.environment == value.environment, let installed = subscription.billingKey {
                referenced = try client.cipher.decrypt(installed).utf8.elementsEqual(plain.utf8)
            }
            if !referenced {
                let id = try current.requireID()
                let peers = try await BillingConfirmation.query(on: tx).filter(\.$organizationID == current.organizationID)
                    .filter(\.$id != id).filter(\.$state ~~ ["ready", "issuing", "processing"])
                    .group(.or) { $0.filter(\.$state == "processing").filter(\.$expiresAt > at) }.all()
                for peer in peers {
                    let expected = try input(peer)
                    guard expected.environment == value.environment else { continue }
                    if value.purpose == "key-cleanup", !(peer.state == "processing" && expected.invoiceID != nil) { continue }
                    if let candidate = peer.billingKey, try client.cipher.decrypt(candidate).utf8.elementsEqual(plain.utf8) { referenced = true; break }
                }
                if value.purpose != "key-cleanup", !referenced, peers.contains(where: { $0.state == "issuing" }) { return nil }
            }
            if referenced {
                current.billingKey = nil; current.authKey = nil; current.state = "closed"
                try await current.update(on: tx)
                return nil
            }
            current.cleanupAttemptedAt = at
            try await current.update(on: tx)
            return (plain, key)
        }
        guard let deletion else { return }
        // A failed DELETE retains the encrypted key and intent for recovery.
        do { try await client.deleteBillingKey(deletion.plain) }
        catch { return }
        try await database.transaction { tx in
            try await BillingController.lock(row.organizationID, on: tx)
            guard let current = try await BillingConfirmation.find(row.id, on: tx),
                  current.state == "cleanup", current.billingKey == deletion.encrypted else { return }
            let aliases = try await BillingConfirmation.query(on: tx).filter(\.$organizationID == row.organizationID)
                .filter(\.$state == "cleanup").all()
            for alias in aliases {
                guard let expected = try? input(alias), expected.environment == value.environment,
                      expected.credentialID == value.credentialID, let encrypted = alias.billingKey,
                      let decoded = try? client.cipher.decrypt(encrypted), decoded.utf8.elementsEqual(deletion.plain.utf8) else { continue }
                alias.billingKey = nil; alias.authKey = nil; alias.state = "closed"
                try await alias.update(on: tx)
            }
        }
    }

    static func issue(_ row: BillingConfirmation, client: any TossClient) async throws -> TossBillingKey {
        let value = try input(row)
        guard value.environment == client.environment, value.credentialID == client.credentialID,
              let authKey = row.authKey else { throw Abort(.conflict) }
        return try await client.issueBillingKey(authKey: client.cipher.decrypt(authKey), customerKey: value.customerKey,
            idempotencyKey: "sr_issue_" + row.requireID().uuidString.lowercased())
    }

    static func recoverCleanup(id: UUID, database: any Database, client: any TossClient, at: Date) async throws -> Bool {
        let selected = try await database.transaction { tx -> BillingConfirmation? in
            guard let candidate = try await BillingConfirmation.find(id, on: tx) else { return nil }
            try await BillingController.lock(candidate.organizationID, on: tx)
            guard let row = try await BillingConfirmation.find(id, on: tx),
                  ["issuing", "ready", "cleanup"].contains(row.state),
                  row.state == "cleanup" || row.expiresAt <= at,
                  row.cleanupAttemptedAt.map({ at.timeIntervalSince($0) >= 60 }) ?? true else { return nil }
            row.state = "cleanup"; row.cleanupAttemptedAt = at
            try await row.update(on: tx)
            return row
        }
        guard var row = selected else { return false }
        let value = try input(row)
        guard value.environment == client.environment, value.credentialID == client.credentialID else { throw Abort(.conflict) }
        if row.billingKey == nil {
            // The idempotency cache cannot safely recover an unknown issue beyond its documented window.
            guard at.timeIntervalSince(row.createdAt) < 15 * 86_400 else { throw Abort(.conflict) }
            let receipt = try await issue(row, client: client)
            let encrypted = try client.cipher.encrypt(receipt.billingKey)
            let recovered = row
            row = try await database.transaction { tx in
                try await BillingController.lock(recovered.organizationID, on: tx)
                guard let current = try await BillingConfirmation.find(id, on: tx) else { throw Abort(.gone) }
                if current.state == "cleanup", current.billingKey == nil, current.authKey == recovered.authKey {
                    current.billingKey = encrypted; current.authKey = nil; current.paymentMethod = receipt.cardSummary
                    current.merchantID = receipt.merchantID
                    try await current.update(on: tx)
                }
                return current
            }
        }
        try await cleanup(row, database: database, client: client, at: at)
        return try await BillingConfirmation.find(id, on: database)?.state == "closed"
    }

    static func confirmedRow(_ req: Request, id: UUID, on db: any Database) async throws -> BillingConfirmation {
        let org = try await owner(req, on: db)
        let actor = try OrgController.actor(req).userID
        guard let row = try await BillingConfirmation.find(id, on: db), row.organizationID == org,
              row.actorID == actor else { throw Abort(.notFound) }
        return row
    }

    static func validate(_ row: BillingConfirmation, subscription: OrganizationSubscription, client: any TossClient,
                         on db: any Database) async throws -> BillingConfirmationInput {
        let value = try input(row)
        guard row.state == "ready", row.expiresAt > Date(), row.billingKey != nil,
              ["start", "resume", "usage"].contains(value.purpose), value.environment == client.environment,
              value.credentialID == client.credentialID,
              subscription.environment == client.environment, subscription.customerKey == value.customerKey,
              try state(subscription) == value.subscriptionState,
              let organization = try await Organization.find(row.organizationID, on: db),
              organization.name == value.organizationName else { throw Abort(.conflict) }
        if let id = value.invoiceID {
            let invoice = try await BillingInvoices.unpaid(id, org: row.organizationID, environment: client.environment, on: db)
            guard value.purpose == "usage", value.amountWon == invoice.amountWon,
                  try BillingInvoices.fingerprint(invoice) == value.invoiceState else { throw Abort(.conflict) }
        } else if value.purpose == "usage" { throw Abort(.conflict) }
        _ = try review(row)
        return value
    }

    static func result(_ req: Request, id: UUID, database: any Database) async throws -> Response {
        let row = try await database.transaction { tx in try await confirmedRow(req, id: id, on: tx) }
        if let id = try input(row).invoiceID, ["completed", "cleanup", "closed"].contains(row.state) {
            let value = try await database.transaction { tx in
                let org = try await owner(req, on: tx)
                let invoice = try await BillingInvoices.owned(id, org: org, environment: req.application.tossClient!.environment, on: tx)
                let pending = try await BillingInvoices.pending(org: org, environment: invoice.environment, on: tx)
                let subscription = try await BillingController.subscription(org, on: tx)
                let views = try await BillingInvoices.views([invoice], pending: pending, subscription: subscription, on: tx)
                guard let view = views.first else { throw Abort(.serviceUnavailable) }
                return view
            }
            return try BillingController.response(value)
        }
        if row.state == "completed" { return try await BillingController().snapshot(req) }
        guard row.state == "processing" else { throw Abort(.conflict) }
        let response = try BillingController.response(Progress(confirmationID: id, state: row.state))
        response.status = .accepted
        return response
    }

    static func status(_ req: Request, id: UUID) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let db = try BillingController.database(req)
        let row = try await db.transaction { tx in
            let row = try await confirmedRow(req, id: id, on: tx)
            if row.state == "ready" {
                guard let subscription = try await BillingController.subscription(row.organizationID, on: tx) else { throw Abort(.notFound) }
                _ = try await validate(row, subscription: subscription, client: client, on: tx)
            }
            return row
        }
        if row.state == "ready" { return try BillingController.response(review(row)) }
        return try await result(req, id: id, database: db)
    }

    static func confirm(_ req: Request, id: UUID) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let db = try BillingController.database(req)
        let row = try await db.transaction { tx in
            let row = try await confirmedRow(req, id: id, on: tx)
            let prior = try input(row)
            if ["completed", "processing"].contains(row.state) || (prior.invoiceID != nil && ["cleanup", "closed"].contains(row.state)) { return row }
            guard let subscription = try await BillingController.subscription(row.organizationID, on: tx) else { throw Abort(.notFound) }
            _ = try await validate(row, subscription: subscription, client: client, on: tx)
            return row
        }
        guard row.state == "ready" else { return try await result(req, id: id, database: db) }
        let value = try input(row)
        if value.purpose == "usage" {
            try await BillingInvoiceSettlement.perform(req, row: row, database: db, client: client)
        } else if value.purpose == "resume" {
            try await db.transaction { tx in
                let current = try await confirmedRow(req, id: id, on: tx)
                if current.state == "completed" { return }
                guard let subscription = try await BillingController.subscription(current.organizationID, on: tx) else { throw Abort(.notFound) }
                _ = try await validate(current, subscription: subscription, client: client, on: tx)
                _ = try await detachKey(subscription, client: client, on: tx)
                subscription.billingKey = current.billingKey
                subscription.usageAuthorizationID = id; subscription.usageAuthorizedAt = Date()
                subscription.merchantID = current.merchantID; subscription.credentialID = client.credentialID
                subscription.status = .active
                try await subscription.update(on: tx)
                current.state = "completed"; current.billingKey = nil
                try await current.update(on: tx)
                try await BillingController.audit(req, org: current.organizationID, action: "authorize", on: tx)
            }
        } else {
            _ = try await BillingCharge.perform(org: row.organizationID, database: db, client: client, at: Date(), renewal: false,
                confirmation: .init(id: id, start: value.start, end: value.end, actorID: row.actorID, merchantID: row.merchantID), prepare: { subscription, tx in
                    let current = try await confirmedRow(req, id: id, on: tx)
                    if ["completed", "processing"].contains(current.state) { return false }
                    _ = try await validate(current, subscription: subscription, client: client, on: tx)
                    _ = try await detachKey(subscription, client: client, on: tx)
                    subscription.billingKey = current.billingKey
                    subscription.usageAuthorizationID = id; subscription.usageAuthorizedAt = Date()
                    subscription.merchantID = current.merchantID; subscription.credentialID = client.credentialID
                    try await subscription.update(on: tx)
                    current.state = "processing"
                    try await current.update(on: tx)
                    return true
                }, audit: { success, tx in
                    if success, let current = try await BillingConfirmation.find(id, on: tx), current.state == "processing" {
                        current.state = "completed"; current.billingKey = nil
                        try await current.update(on: tx)
                    }
                    try await BillingController.audit(req, org: row.organizationID, action: "charge",
                        outcome: success ? .success : .failure, on: tx)
                })
        }
        return try await result(req, id: id, database: db)
    }
}
