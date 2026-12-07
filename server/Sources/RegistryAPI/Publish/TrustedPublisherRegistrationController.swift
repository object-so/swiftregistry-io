import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct TrustedPublisherRegistrationController: RouteCollection {
    private struct Input: Content {
        let packageID: UUID
        let subject: String
        let repositoryID: String
        let repositoryOwnerID: String
        let workflowRef: String
        let ref: String
        let refType: String
        let event: String
        let environment: String?
        let runnerEnvironment: String
        let reusableWorkflow: GitHubTrustedPublishing.ReusableWorkflow?
    }

    private struct Registration: Content {
        let id: UUID
        let packageID: UUID
        let audience: String
        let status: String
    }

    func boot(routes: any RoutesBuilder) throws {
        let registrations = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id", "trusted-publishers")
        registrations.get(use: list)
        registrations.on(.POST, body: .stream, use: create)
        registrations.delete(":registrationID", use: revoke)
    }

    private func owner(_ req: Request, on database: any Database) async throws -> (organization: UUID, actor: UUID) {
        let org = try OrgController.uuidParam(req, "id"), actor = try OrgController.actor(req).userID
        _ = try PublishJobs.sql(database)
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(database, org: org, caller: actor) }
        catch OrgStoreError.notFound { throw Abort(.notFound) }
        guard try await PublishJobs.sql(database).raw("""
            SELECT id FROM organizations WHERE id = \(bind: org) FOR KEY SHARE
            """).first() != nil else { throw Abort(.notFound) }
        return (org, actor)
    }

    private func list(_ req: Request) async throws -> Response {
        let values = try await req.db.transaction { tx in
            let (org, _) = try await owner(req, on: tx)
            let rows = try await PublishJobs.sql(tx).raw("""
                SELECT r.id, r.package_id, r.policy_json, r.disabled_at, r.revoked_at
                FROM trusted_publisher_registrations r
                JOIN packages p ON p.id = r.package_id
                JOIN scopes s ON s.id = p.scope_id AND s.organization_id = r.organization_id
                WHERE r.organization_id = \(bind: org) ORDER BY r.created_at DESC, r.id LIMIT 100
                """).all()
            return try rows.map { row -> Registration in
                let policy = try JSONDecoder().decode(GitHubTrustedPublishing.self,
                    from: Data(row.decode(column: "policy_json", as: String.self).utf8))
                let revoked = try row.decode(column: "revoked_at", as: Date?.self) != nil
                let disabled = try row.decode(column: "disabled_at", as: Date?.self) != nil
                return try Registration(id: row.decode(column: "id", as: UUID.self),
                    packageID: row.decode(column: "package_id", as: UUID.self),
                    audience: policy.audience, status: revoked ? "revoked" : (disabled ? "pending" : "active"))
            }
        }
        return try response(values)
    }

    private func create(_ req: Request) async throws -> Response {
        let input = try await SigningController.decode(Input.self, req, maxBytes: 8_192)
        let id = UUID()
        let base = try req.registryBaseURL().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let audience = "\(base)/api/publish/trusted/\(id.uuidString.lowercased())/exchange"
        let policy = GitHubTrustedPublishing(audience: audience, subject: input.subject,
            repositoryID: input.repositoryID, repositoryOwnerID: input.repositoryOwnerID,
            workflowRef: input.workflowRef, ref: input.ref, refType: input.refType, event: input.event,
            environment: input.environment, runnerEnvironment: input.runnerEnvironment, reusableWorkflow: input.reusableWorkflow)
        do { try policy.validateRegistration() } catch { throw Abort(.unprocessableEntity) }
        let json = String(decoding: try JSONEncoder().encode(policy), as: UTF8.self)

        try await req.db.transaction { tx in
            let (org, actor) = try await owner(req, on: tx)
            let sql = try PublishJobs.sql(tx)
            guard try await sql.raw("""
                SELECT p.id FROM packages p JOIN scopes s ON s.id = p.scope_id
                WHERE p.id = \(bind: input.packageID) AND s.organization_id = \(bind: org)
                FOR SHARE OF p, s
                """).first() != nil else { throw Abort(.notFound) }
            try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json, disabled_at)
                VALUES (\(bind: id), \(bind: org), \(bind: input.packageID), \(bind: json), now())
                """).run()
            try await FluentOrgStore(database: tx, clientIP: AuthGuard.clientIP(req)).recordAudit(on: tx, org: org, caller: actor,
                subject: id.uuidString, action: "trusted_publishing.registration.requested")
        }
        return try response(Registration(id: id, packageID: input.packageID, audience: audience, status: "pending"), status: .created)
    }

    private func revoke(_ req: Request) async throws -> Response {
        let id = try OrgController.uuidParam(req, "registrationID")
        try await req.db.transaction { tx in
            let (org, actor) = try await owner(req, on: tx)
            let sql = try PublishJobs.sql(tx)
            guard let row = try await sql.raw("""
                SELECT revoked_at FROM trusted_publisher_registrations
                WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR UPDATE
                """).first() else { throw Abort(.notFound) }
            if try row.decode(column: "revoked_at", as: Date?.self) != nil { return }
            try await sql.raw("""
                UPDATE trusted_publisher_registrations SET revoked_at = now(), disabled_at = now()
                WHERE id = \(bind: id) AND organization_id = \(bind: org)
                """).run()
            try await FluentOrgStore(database: tx, clientIP: AuthGuard.clientIP(req)).recordAudit(on: tx, org: org, caller: actor,
                subject: id.uuidString, action: "trusted_publishing.registration.revoked")
        }
        return Response(status: .noContent, headers: ["Cache-Control": "private, no-store"])
    }

    private func response(_ value: some Content, status: HTTPResponseStatus = .ok) throws -> Response {
        let result = Response(status: status)
        try result.content.encode(value)
        result.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return result
    }
}
