import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct InvitationSummary: Content {
    let id: UUID
    let email: String
    let role: String
    let expiresAt: Date
}

struct InvitationStore: Sendable {
    let database: any Database

    static func summary(_ row: OrganizationInvitation) throws -> InvitationSummary {
        try .init(id: row.requireID(), email: row.email, role: row.role.rawValue, expiresAt: row.expiresAt)
    }

    static func authorize(_ tx: any Database, org: UUID, caller: UUID) async throws {
        guard tx is any SQLDatabase else { throw Abort(.serviceUnavailable) }
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller) }
        catch OrgStoreError.notFound { throw Abort(.notFound) }
    }

    static func audit(_ action: String, org: UUID, caller: UUID, subject: String, on tx: any Database) async throws {
        guard let organization = try await Organization.find(org, on: tx), let user = try await User.find(caller, on: tx) else { throw Abort(.notFound) }
        try await AuditEvent(organizationID: org, organizationLabel: organization.slug, actorID: caller,
                             actorLabel: user.email, action: action, subject: subject, outcome: .success).create(on: tx)
    }

    func create(org: UUID, caller: UUID, email: String, role: String, tokenHash: String, now: Date = Date()) async throws -> InvitationSummary {
        let email = EmailNormalization.normalize(email)
        guard EmailNormalization.isValid(email), email.utf8.count <= 254,
              let role = MembershipRole(rawValue: role), role != .owner,
              Checksum.isSHA256Hex(tokenHash) else { throw Abort(.unprocessableEntity) }
        return try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            // Owner rows serialize all invitation mutations, including concurrent reissues.
            try await OrganizationInvitation.query(on: tx).filter(\.$organization.$id == org).filter(\.$email == email)
                .filter(\.$acceptedAt == nil).filter(\.$revokedAt == nil).set(\.$revokedAt, to: now).update()
            let row = OrganizationInvitation()
            row.$organization.id = org; row.email = email; row.role = role; row.tokenHash = tokenHash
            row.invitedBy = caller; row.expiresAt = now.addingTimeInterval(7 * 86400)
            try await row.create(on: tx)
            try await Self.audit("org.invitation.created", org: org, caller: caller, subject: email, on: tx)
            return try Self.summary(row)
        }
    }

    func list(org: UUID, caller: UUID, now: Date = Date()) async throws -> [InvitationSummary] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            return try await OrganizationInvitation.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$acceptedAt == nil).filter(\.$revokedAt == nil).filter(\.$expiresAt > now).sort(\.$email).all().map(Self.summary)
        }
    }

    func cancel(org: UUID, caller: UUID, invitationID: UUID) async throws {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            guard let row = try await OrganizationInvitation.find(invitationID, on: tx), row.$organization.id == org,
                  row.acceptedAt == nil, row.revokedAt == nil else { throw Abort(.notFound) }
            row.revokedAt = Date()
            try await row.update(on: tx)
            try await Self.audit("org.invitation.canceled", org: org, caller: caller, subject: row.email, on: tx)
        }
    }

    func accept(userID: UUID, tokenHash: String, now: Date = Date()) async throws {
        guard let candidate = try await OrganizationInvitation.query(on: database).filter(\.$tokenHash == tokenHash).first() else { throw Abort(.notFound) }
        try await database.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            // Same owner lock as create/cancel; no caller owner authorization is required to accept.
            _ = try await sql.raw("SELECT user_id FROM memberships WHERE organization_id = \(bind: candidate.$organization.id) AND role = 'owner' ORDER BY user_id FOR UPDATE").all()
            guard let row = try await OrganizationInvitation.find(candidate.id, on: tx), row.acceptedAt == nil, row.revokedAt == nil,
                  row.expiresAt > now, row.email == user.email, row.role != .owner else { throw Abort(.notFound) }
            guard try await AccountEmailVerification.query(on: tx).filter(\.$user.$id == userID)
                .filter(\.$email == user.email).first() != nil else { throw RegistryAbort(.forbidden(detail: "이메일 인증이 필요합니다")) }
            guard try await Membership.query(on: tx).filter(\.$organization.$id == row.$organization.id).filter(\.$user.$id == userID).first() == nil else { throw Abort(.conflict) }
            try await Membership(userID: userID, organizationID: row.$organization.id, role: row.role).create(on: tx)
            row.acceptedAt = now
            try await row.update(on: tx)
            try await Self.audit("org.invitation.accepted", org: row.$organization.id, caller: userID, subject: user.email, on: tx)
        }
    }

    func rename(org: UUID, caller: UUID, name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Abort(.unprocessableEntity) }
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            guard let row = try await Organization.find(org, on: tx) else { throw Abort(.notFound) }
            row.name = name
            try await row.update(on: tx)
            try await Self.audit("org.updated", org: org, caller: caller, subject: row.slug, on: tx)
        }
    }

    func delete(org: UUID, caller: UUID, confirmSlug: String) async throws {
        try await database.transaction { tx in
            guard try await Membership.query(on: tx).filter(\.$organization.$id == org).filter(\.$user.$id == caller).filter(\.$role == .owner).first() != nil else { throw Abort(.notFound) }
            try await SSOController.lockConfiguration(org, on: tx)
            try await Self.authorize(tx, org: org, caller: caller)
            guard let sql = tx as? any SQLDatabase, let row = try await Organization.find(org, on: tx) else { throw Abort(.notFound) }
            guard row.slug == confirmSlug else { throw Abort(.unprocessableEntity) }
            _ = try await sql.raw("SELECT id FROM organizations WHERE id = \(bind: org) FOR UPDATE").all()
            // Block a concurrent package insert through its FK to a scope while counting packages.
            _ = try await sql.raw("SELECT id FROM scopes WHERE organization_id = \(bind: org) ORDER BY id FOR UPDATE").all()
            struct Count: Decodable { let count: Int }
            let count = try await sql.raw("SELECT count(*)::int AS count FROM packages p JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: org)").first(decoding: Count.self)
            guard count?.count == 0 else { throw Abort(.conflict, reason: "Organization contains packages.") }
            try await Self.audit("org.deleted", org: org, caller: caller, subject: row.slug, on: tx)
            try await row.delete(on: tx)
        }
    }
}
