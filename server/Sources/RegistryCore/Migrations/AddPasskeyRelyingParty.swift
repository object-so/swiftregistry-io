import FluentKit
import Foundation
import SQLKit

public enum PasskeyRelyingPartyMigrationError: Error, Equatable {
    case invalidOriginalRP
    case originalRPRequired
    case sqlDatabaseRequired
}

/// Preserve registration provenance; never infer an existing key's RP from a new application origin.
public struct AddPasskeyRelyingParty: AsyncMigration {
    let originalRPID: String?

    public init(originalRPID: String? = nil) { self.originalRPID = originalRPID }

    public func prepare(on database: any Database) async throws {
        let original: String?
        if let value = originalRPID, !value.isEmpty {
            guard value.utf8.count <= 253, let url = URL(string: "https://" + value),
                  url.host?.lowercased() == value.lowercased(), url.port == nil,
                  url.user == nil, url.password == nil, url.path.isEmpty,
                  url.query == nil, url.fragment == nil else { throw PasskeyRelyingPartyMigrationError.invalidOriginalRP }
            original = value.lowercased()
        } else { original = nil }
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw PasskeyRelyingPartyMigrationError.sqlDatabaseRequired }
            try await sql.raw("SET LOCAL lock_timeout = '5s'").run()
            try await sql.raw("LOCK TABLE user_passkeys IN ACCESS EXCLUSIVE MODE").run()
            let count = try await UserPasskey.query(on: tx).count()
            guard count == 0 || original != nil else { throw PasskeyRelyingPartyMigrationError.originalRPRequired }
            if let original {
                // The default also labels concurrent old writers with their explicitly configured original RP.
                try await sql.raw("ALTER TABLE user_passkeys ADD COLUMN relying_party_id TEXT NOT NULL DEFAULT \(literal: original)").run()
            } else {
                try await sql.raw("ALTER TABLE user_passkeys ADD COLUMN relying_party_id TEXT NOT NULL").run()
            }
            try await sql.raw("ALTER TABLE user_passkeys ADD CONSTRAINT passkey_relying_party_valid CHECK (char_length(relying_party_id) BETWEEN 1 AND 253)").run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(UserPasskey.schema).deleteField("relying_party_id").update()
    }
}
