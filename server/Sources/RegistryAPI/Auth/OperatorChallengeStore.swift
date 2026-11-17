import Fluent
import Foundation
import RegistryCore
import SQLKit

struct OperatorChallengeStore: Sendable {
    let database: any Database
    let tokens: TokenHasher

    func issue(operatorID: UUID?, purpose: OperatorChallengePurpose, bindingHash: String,
               context: Data, now: Date = Date(), expiresAt: Date) async throws -> String {
        guard isOperatorTokenHash(bindingHash), !context.isEmpty, context.count <= 16_384,
              expiresAt > now, expiresAt <= now.addingTimeInterval(300) else { throw Failure.invalid }
        let challenge = PasskeyController.base64(TOTP.newSecret())
        let id = UUID(), row = OperatorChallenge()
        row.id = id; row.$account.id = operatorID; row.purpose = purpose
        row.tokenHash = tokens.hash(challenge); row.bindingHash = bindingHash
        row.context = try tokens.sealOperatorChallenge(context, challengeID: id, operatorID: operatorID, purpose: purpose)
        row.createdAt = now; row.expiresAt = expiresAt
        try await row.create(on: database)
        return challenge
    }

    func consume(challenge: String, operatorID: UUID?, purpose: OperatorChallengePurpose,
                 bindingHash: String, now: Date = Date()) async throws -> Data {
        guard isOperatorTokenHash(bindingHash),
              let bytes = try? PasskeyController.decode(challenge), bytes.count == 32 else { throw Failure.invalid }
        let hash = tokens.hash(challenge)
        let consumed = try await database.transaction { tx -> (UUID, Data)? in
            guard let sql = tx as? any SQLDatabase else { throw Failure.sqlRequired }
            _ = try await sql.raw("SELECT id FROM operator_challenges WHERE token_hash = \(bind: hash) FOR UPDATE").all()
            guard let row = try await OperatorChallenge.query(on: tx).filter(\.$tokenHash == hash).first(),
                  row.$account.id == operatorID, row.purpose == purpose,
                  TokenHasher.constantTimeEquals(row.bindingHash, bindingHash) else { return nil }
            let value = (try row.requireID(), row.context), valid = row.expiresAt > now
            try await row.delete(on: tx)
            return valid ? value : nil
        }
        guard let (id, encrypted) = consumed else { throw Failure.invalid }
        // Consumption commits before cryptographic verification so failed assertions cannot replay.
        return try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: operatorID, purpose: purpose)
    }

    enum Failure: Error { case invalid, sqlRequired }
}
