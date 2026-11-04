import FluentKit
import Foundation

public enum AdminOwnerCreationError: Error, Equatable, Sendable {
    case invalidEmail
    case differentMembershipRole
    case organizationOwnedElsewhere
}

/// Administrator-only provisioning; no password or demo artifacts are created.
public enum AdminOwnerCreation {
    /// Returns true if provisioning changed account state; a repeat leaves all rows untouched.
    public static func run(email: String, organizationName: String, organizationSlug: String,
                           on database: any Database) async throws -> Bool {
        let email = EmailNormalization.normalize(email)
        guard EmailNormalization.isValid(email) else { throw AdminOwnerCreationError.invalidEmail }
        let candidate = try Organization(name: organizationName, slug: organizationSlug)
        return try await database.transaction { tx in
            var changed = false
            let user: User
            if let existing = try await User.query(on: tx).filter(\.$email == email).first() {
                user = existing
            } else {
                user = User(email: email, name: organizationName)
                try await user.create(on: tx)
                changed = true
            }
            let organization: Organization
            var createdOrganization = false
            if let existing = try await Organization.query(on: tx).filter(\.$slug == candidate.slug).first() {
                organization = existing
            } else {
                organization = candidate
                try await organization.create(on: tx)
                createdOrganization = true
                changed = true
            }
            let userID = try user.requireID(), organizationID = try organization.requireID()
            if let membership = try await Membership.query(on: tx)
                .filter(\.$user.$id == userID).filter(\.$organization.$id == organizationID).first() {
                guard membership.role == .owner else { throw AdminOwnerCreationError.differentMembershipRole }
            } else {
                // Never grant ownership of a pre-existing organization; a mistyped slug must not take over another tenant.
                guard createdOrganization else { throw AdminOwnerCreationError.organizationOwnedElsewhere }
                try await Membership(userID: userID, organizationID: organizationID, role: .owner).create(on: tx)
                changed = true
            }
            // Proofs are unique per user and must match the user's current email.
            let proof = try AccountEmailVerification(userID: userID, email: email, verifiedAt: Date())
            if let existing = try await AccountEmailVerification.query(on: tx).filter(\.$user.$id == userID).first() {
                if existing.email != email {
                    existing.email = proof.email
                    existing.verifiedAt = proof.verifiedAt
                    try await existing.update(on: tx)
                    changed = true
                }
            } else {
                try await proof.create(on: tx)
                changed = true
            }
            if changed {
                try await AuditEvent(organizationID: organizationID, organizationLabel: organization.slug,
                                     action: "admin.owner.created", subject: userID.uuidString,
                                     outcome: .success).create(on: tx)
            }
            return changed
        }
    }
}
