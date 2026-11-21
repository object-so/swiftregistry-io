import Fluent
import Foundation
import RegistryCore
import Vapor

extension OperatorAuthController {
    struct OperatorAuditItem: Content, Sendable {
        let id: UUID
        let actorID: UUID?
        let subjectID: UUID?
        let action: String
        let outcome: String
        let createdAt: Date
    }

    func listOperatorAudit(_ req: Request) async throws -> Response {
        let name = OperatorCookie.sessionName(production: req.application.environment == .production)
        guard let tokens = req.application.tokenHasher,
              let token = req.cookies[name]?.string, let expected = req.operatorActor else {
            throw RegistryAbort(.unauthorized(instance: req.url.path))
        }
        let limit = min(max(req.query[Int.self, at: "limit"] ?? 50, 1), 100)
        let hash = tokens.hash(token)
        let store = OperatorSessionStore(database: req.db, relyingPartyID: origin.relyingPartyID)
        return try await req.db.transaction { tx in
            guard let actor = try await store.resolve(tokenHash: hash, on: tx), actor.id == expected.id else {
                throw RegistryAbort(.unauthorized(instance: req.url.path))
            }
            guard actor.roles.contains(.superadmin) || actor.roles.contains(.auditor) else {
                throw RegistryAbort(.forbidden(instance: req.url.path))
            }
            let items = try await Self.auditItems(on: tx, limit: limit)
            try await Self.audit(actorID: actor.id, action: "operator.audit.read", outcome: "success", on: tx)
            let response = Response(status: .ok)
            try response.content.encode(items)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        }
    }

    static func auditItems(on tx: any Database, limit: Int) async throws -> [OperatorAuditItem] {
        let rows = try await OperatorAuditEvent.query(on: tx)
            .sort(\.$createdAt, .descending)
            .sort(\.$id, .descending)
            .limit(limit)
            .all()
        return try rows.map { row in
            try OperatorAuditItem(id: row.requireID(), actorID: row.actorID, subjectID: row.subjectID,
                                  action: row.action, outcome: row.outcome, createdAt: row.createdAt)
        }
    }
}
