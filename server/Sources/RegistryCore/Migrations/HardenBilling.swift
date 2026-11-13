import FluentKit
import Foundation
import SQLKit

public struct AddBillingState: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingKeyCipher.Failure.invalidKey }
        // Historical subscriptions were issued with test keys. Never infer live from the current deployment.
        try await sql.raw("ALTER TABLE organization_subscriptions ADD COLUMN environment TEXT NOT NULL DEFAULT 'test' CHECK (environment IN ('test', 'live'))").run()
        try await sql.raw("ALTER TABLE billing_payment_attempts ADD COLUMN payment_status TEXT NOT NULL DEFAULT 'pending', ADD COLUMN last_event_at TIMESTAMPTZ, ADD COLUMN balance_won BIGINT").run()
        try await sql.raw("UPDATE billing_payment_attempts SET payment_status = 'paid' WHERE completed = true").run()
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(BillingPaymentAttempt.schema).deleteField("payment_status").deleteField("last_event_at").deleteField("balance_won").update()
        try await database.schema(OrganizationSubscription.schema).deleteField("environment").update()
    }
}

public struct EncryptBillingKeys: AsyncMigration {
    private let cipher: BillingKeyCipher?
    private let keyPath: String?
    public init(cipher: BillingKeyCipher? = nil, keyPath: String? = ProcessInfo.processInfo.environment["BILLING_KEY_ENCRYPTION_KEY_FILE"]) {
        self.cipher = cipher
        self.keyPath = keyPath
    }
    public func prepare(on database: any Database) async throws {
        // A silent driver prevents query bind values from reaching logs on failures.
        let rows = try await OrganizationSubscription.query(on: database).field(\.$id).field(\.$billingKey).all()
        let plaintext = rows.filter { $0.billingKey.map { !$0.hasPrefix("v1:") } ?? false }
        guard !plaintext.isEmpty else { return }
        let cipher = try self.cipher ?? BillingKeyCipher.load(path: keyPath)
        for row in plaintext {
            row.billingKey = try cipher.encrypt(row.billingKey!)
            do { try await row.update(on: database) }
            catch { throw BillingKeyCipher.Failure.invalidCiphertext }
        }
    }
    /// Irreversible: rollback must use code that understands v1 ciphertext.
    public func revert(on database: any Database) async throws {}
}
