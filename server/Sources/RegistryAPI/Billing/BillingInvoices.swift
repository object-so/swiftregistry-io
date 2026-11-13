import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct BillingInvoiceView: Content {
    let id: UUID
    let organizationID: UUID
    let environment: String
    let period: String
    let revision: Int
    let periodStart: Date
    let periodEnd: Date
    let transferBytes: Int64
    let includedBytes: Int64
    let ratePerGBWon: Int
    let previousAmountWon: Int
    let amountWon: Int
    let collectedWon: Int
    let creditedWon: Int
    let balanceWon: Int
    let status: String
    let reconciling: Bool
    let issuedAt: Date
    let settlementMode: String
    let firstUsageAt: Date?
    let lastUsageAt: Date?
    let usageTransferBytes: Int64?
}

struct BillingInvoicePage: Content {
    let items: [BillingInvoiceView]
    let page: Int
    let perPage: Int
    let hasMore: Bool
}

enum BillingInvoices {
    struct Query: Decodable { let page: Int?; let perPage: Int? }

    static func owned(_ id: UUID, org: UUID, environment: String, on db: any Database) async throws -> BillingUsageInvoice {
        guard let row = try await BillingUsageInvoice.query(on: db).filter(\.$id == id)
            .filter(\.$organizationID == org).filter(\.$environment == environment).first() else { throw Abort(.notFound) }
        return row
    }

    static func fingerprint(_ row: BillingUsageInvoice) throws -> String {
        BillingConfirmations.hash(try row.requireID().uuidString + ":\(row.amountWon):\(row.collectedWon):\(row.creditedWon)")
    }

    static func unpaid(_ id: UUID, org: UUID, environment: String, on db: any Database) async throws -> BillingUsageInvoice {
        let row = try await owned(id, org: org, environment: environment, on: db)
        let checking = try await Self.pending(org: org, environment: environment, on: db)
        guard row.amountWon > 0, row.collectedWon == 0, row.creditedWon == 0, !checking.contains(id) else { throw Abort(.conflict) }
        return row
    }

    static func hasDraft(_ id: UUID, org: UUID, on db: any Database, at: Date) async throws -> Bool {
        guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        struct Draft: Decodable { let present: Bool }
        return try await sql.raw("""
            SELECT EXISTS (SELECT 1 FROM billing_confirmations WHERE organization_id = \(bind: org)
              AND input_json::jsonb->>'invoiceID' = \(bind: id.uuidString)
              AND (state = 'processing' OR (state IN ('issuing','ready') AND expires_at > \(bind: at)))) AS present
            """).first(decoding: Draft.self)?.present == true
    }

    static func pending(org: UUID, environment: String, on db: any Database) async throws -> Set<UUID> {
        guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        struct Pending: Decodable { let id: UUID }
        let rows = try await sql.raw("""
            SELECT DISTINCT (request_json::jsonb->>'invoiceID')::uuid AS id FROM billing_payment_attempts
            WHERE organization_id = \(bind: org) AND environment = \(bind: environment)
              AND reconciliation_pending = true AND request_json::jsonb->>'invoiceID' IS NOT NULL
            """).all(decoding: Pending.self)
        return Set(rows.map(\.id))
    }

    static func views(_ rows: [BillingUsageInvoice], pending: Set<UUID>, subscription: OrganizationSubscription?,
                      on db: any Database) async throws -> [BillingInvoiceView] {
        guard !rows.isEmpty else { return [] }
        guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        let ids = try rows.map { try $0.requireID().uuidString }
        let encoded = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        struct UsageRange: Decodable { let id: UUID; let first_usage_at: Date; let last_usage_at: Date; let usage_transfer_bytes: Int64 }
        let ranges = try await sql.raw("""
            SELECT m.invoice_id AS id, MIN(t.created_at) AS first_usage_at, MAX(t.created_at) AS last_usage_at,
              SUM(t.bytes)::bigint AS usage_transfer_bytes
            FROM billing_usage_invoice_entries m JOIN billing_usage_entries t ON t.id = m.entry_id
            JOIN billing_usage_invoices i ON i.id = m.invoice_id
              AND i.organization_id = t.organization_id AND i.environment = t.environment
            WHERE m.invoice_id IN (SELECT value::uuid FROM jsonb_array_elements_text(\(bind: encoded)::jsonb))
            GROUP BY m.invoice_id
            """).all(decoding: UsageRange.self)
        let byID = Dictionary(uniqueKeysWithValues: ranges.map { ($0.id, $0) })
        return try rows.map { row in
            let id = try row.requireID(), balance = row.amountWon - row.collectedWon - row.creditedWon
            let checking = pending.contains(id)
            let status: String
            if row.amountWon == 0 { status = "no_charge" }
            else if balance > 0 { status = checking ? "processing" : "open" }
            else if row.creditedWon == row.amountWon { status = "credited" }
            else if row.creditedWon > 0 { status = "partial_credited" }
            else { status = "paid" }
            let mode: String
            if checking { mode = "processing" }
            else if balance == 0 { mode = "settled" }
            else if row.collectedWon == 0, row.creditedWon == 0,
                    BillingUsageCollection.permitsAutomaticPayment(row, subscription: subscription) { mode = "automatic" }
            else { mode = "confirmation_required" }
            return BillingInvoiceView(id: id, organizationID: row.organizationID, environment: row.environment,
                period: row.period, revision: row.revision, periodStart: row.periodStart, periodEnd: row.periodEnd,
                transferBytes: row.transferBytes, includedBytes: row.includedBytes, ratePerGBWon: row.ratePerGBWon,
                previousAmountWon: row.previousAmountWon, amountWon: row.amountWon, collectedWon: row.collectedWon,
                creditedWon: row.creditedWon, balanceWon: balance, status: status, reconciling: checking, issuedAt: row.issuedAt,
                settlementMode: mode, firstUsageAt: byID[id]?.first_usage_at, lastUsageAt: byID[id]?.last_usage_at,
                usageTransferBytes: byID[id]?.usage_transfer_bytes)
        }
    }
}

extension BillingController {
    func invoices(_ req: Request) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let result = try await Self.database(req).transaction { db in
            let org = try await BillingConfirmations.owner(req, on: db)
            let query: BillingInvoices.Query
            do { query = try req.query.decode(BillingInvoices.Query.self) } catch { throw Abort(.badRequest) }
            let page = query.page ?? 1, perPage = query.perPage ?? 24
            guard (1...10_000).contains(page), (1...100).contains(perPage) else { throw Abort(.badRequest) }
            let start = (page - 1) * perPage
            let rows = try await BillingUsageInvoice.query(on: db).filter(\.$organizationID == org)
                .filter(\.$environment == client.environment).sort(\.$issuedAt, .descending)
                .sort(\.$revision, .descending).sort(\.$id, .descending).range(start..<(start + perPage + 1)).all()
            let pending = try await BillingInvoices.pending(org: org, environment: client.environment, on: db)
            let subscription = try await Self.subscription(org, on: db)
            let items = try await BillingInvoices.views(Array(rows.prefix(perPage)), pending: pending, subscription: subscription, on: db)
            try await Self.audit(req, org: org, action: "invoices.read", on: db)
            return BillingInvoicePage(items: items, page: page, perPage: perPage, hasMore: rows.count > perPage)
        }
        return try Self.response(result)
    }

    func prepareInvoice(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let id = try OrgController.uuidParam(req, "invoiceID")
        let body: Authorization
        do { body = try req.content.decode(Authorization.self) } catch { throw Abort(.badRequest) }
        guard !body.authKey.isEmpty, body.authKey.utf8.count <= 4096,
              (22...50).contains(body.customerKey.utf8.count) else { throw Abort(.badRequest) }
        return try await BillingConfirmations.authorize(req, body: body, invoiceID: id)
    }

    func invoice(_ req: Request) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let id = try OrgController.uuidParam(req, "invoiceID")
        let result = try await Self.database(req).transaction { db in
            let org = try await BillingConfirmations.owner(req, on: db)
            guard let row = try await BillingUsageInvoice.query(on: db).filter(\.$id == id)
                .filter(\.$organizationID == org).filter(\.$environment == client.environment).first() else { throw Abort(.notFound) }
            let pending = try await BillingInvoices.pending(org: org, environment: client.environment, on: db)
            try await Self.audit(req, org: org, action: "invoices.read", on: db)
            let subscription = try await Self.subscription(org, on: db)
            let views = try await BillingInvoices.views([row], pending: pending, subscription: subscription, on: db)
            guard let view = views.first else { throw Abort(.serviceUnavailable) }
            return view
        }
        return try Self.response(result)
    }
}
