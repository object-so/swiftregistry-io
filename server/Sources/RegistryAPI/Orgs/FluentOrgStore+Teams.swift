import Fluent
import Foundation
import RegistryCore
import SQLKit

struct TeamSummary: Codable, Sendable {
    let id: UUID
    let name: String
    let createdAt: String?

    init(_ team: Team) throws {
        id = try team.requireID()
        name = team.name
        createdAt = TokenController.iso8601(team.createdAt)
    }
}

struct TeamMemberSummary: Codable, Sendable {
    let membershipID: UUID
    let userID: UUID
    let name: String
    let email: String
    let role: MembershipRole
}

enum TeamStoreError: Error { case nameTaken }

extension FluentOrgStore {
    func listTeams(org: UUID, caller: UUID) async throws -> [TeamSummary] {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            return try await Team.query(on: tx).filter(\.$organization.$id == org)
                .sort(\.$name).sort(\.$id).all().map(TeamSummary.init)
        }
    }

    func createTeam(org: UUID, caller: UUID, name: String) async throws -> TeamSummary {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            let team = try Team(organizationID: org, name: name)
            do { try await team.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw TeamStoreError.nameTaken }
                throw error
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: team.requireID().uuidString,
                                  action: "team.created")
            return try TeamSummary(team)
        }
    }

    func renameTeam(org: UUID, caller: UUID, teamID: UUID, name: String) async throws -> TeamSummary {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            let team = try await Self.lockedTeam(tx, org: org, teamID: teamID)
            let validated = try Team(organizationID: org, name: name)
            if team.name != validated.name {
                team.name = validated.name
                do { try await team.update(on: tx) }
                catch {
                    if FluentTokenStore.isUniqueViolation(error) { throw TeamStoreError.nameTaken }
                    throw error
                }
                try await recordAudit(on: tx, org: org, caller: caller, subject: teamID.uuidString,
                                      action: "team.renamed")
            }
            return try TeamSummary(team)
        }
    }

    func deleteTeam(org: UUID, caller: UUID, teamID: UUID) async throws {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            let team = try await Self.lockedTeam(tx, org: org, teamID: teamID)
            try await team.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: teamID.uuidString,
                                  action: "team.deleted")
        }
    }

    func listTeamMembers(org: UUID, caller: UUID, teamID: UUID) async throws -> [TeamMemberSummary] {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            _ = try await Self.lockedTeam(tx, org: org, teamID: teamID)
            let rows = try await TeamMembership.query(on: tx)
                .filter(\.$organization.$id == org).filter(\.$team.$id == teamID)
                .with(\.$membership) { $0.with(\.$user) }.sort(\.$membership.$id).all()
            return rows.map { row in
                let member = row.membership
                return TeamMemberSummary(membershipID: row.$membership.id, userID: member.$user.id,
                                         name: member.user.name, email: member.user.email, role: member.role)
            }
        }
    }

    func addTeamMember(org: UUID, caller: UUID, teamID: UUID, userID: UUID) async throws {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            _ = try await Self.lockedTeam(tx, org: org, teamID: teamID)
            guard let member = try await Membership.query(on: tx)
                .filter(\.$organization.$id == org).filter(\.$user.$id == userID).first() else {
                throw OrgStoreError.memberNotFound
            }
            let membershipID = try member.requireID()
            guard try await TeamMembership.query(on: tx).filter(\.$team.$id == teamID)
                .filter(\.$membership.$id == membershipID).first() == nil else { return }
            try await TeamMembership(organizationID: org, teamID: teamID, membershipID: membershipID).create(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: teamID.uuidString,
                                  action: "team.member.added", detail: "membershipID=\(membershipID.uuidString)")
        }
    }

    func removeTeamMember(org: UUID, caller: UUID, teamID: UUID, membershipID: UUID) async throws {
        try await database.transaction { tx in
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            _ = try await Self.lockedTeam(tx, org: org, teamID: teamID)
            guard let row = try await TeamMembership.query(on: tx)
                .filter(\.$organization.$id == org).filter(\.$team.$id == teamID)
                .filter(\.$membership.$id == membershipID).first() else { throw OrgStoreError.memberNotFound }
            try await row.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: teamID.uuidString,
                                  action: "team.member.removed", detail: "membershipID=\(membershipID.uuidString)")
        }
    }

    private static func lockedTeam(_ tx: any Database, org: UUID, teamID: UUID) async throws -> Team {
        guard let sql = tx as? any SQLDatabase else { throw OrgStoreError.notFound }
        let row = try await sql.raw("SELECT id FROM teams WHERE id = \(bind: teamID) AND organization_id = \(bind: org) FOR UPDATE").first()
        guard row != nil, let team = try await Team.find(teamID, on: tx) else { throw OrgStoreError.notFound }
        return team
    }
}
