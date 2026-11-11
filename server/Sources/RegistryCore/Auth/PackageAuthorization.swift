import FluentKit
import Foundation
import SQLKit

public enum PackagePrincipal: Sendable, Equatable {
    case user(userID: UUID, organizationID: UUID)
    case token(tokenID: UUID, organizationID: UUID)
    case serviceCredential(credentialID: UUID, organizationID: UUID)

    var organizationID: UUID {
        switch self {
        case let .user(_, id), let .token(_, id), let .serviceCredential(_, id): id
        }
    }
}

public enum PackageAuthorizationError: Error { case unavailable }

/// Current DB state only. Public anonymous reads are a separate visibility rule.
/// Writers must serialize revocation and recheck in their committing transaction.
public struct PackageAuthorization: Sendable {
    let database: any Database
    public init(database: any Database) { self.database = database }

    public func allows(_ principal: PackagePrincipal, packageID: UUID, required: TokenScope, now: Date = Date()) async throws -> Bool {
        guard let sql = database as? any SQLDatabase else { throw PackageAuthorizationError.unavailable }
        let condition = Self.predicate(principal, required: required, now: now)
        return try await sql.raw("SELECT p.id FROM packages p WHERE p.id = \(bind: packageID) AND \(condition)").first() != nil
    }

    /// Correlates with the caller's `packages p`, so count/pagination can use the same authorization.
    public static func predicate(_ principal: PackagePrincipal, required: TokenScope, now: Date = Date()) -> SQLQueryString {
        let levels: SQLQueryString
        let scopes: SQLQueryString
        let roles: SQLQueryString
        switch required {
        case .packageRead:
            levels = "IN ('read', 'publish', 'admin')"
            scopes = "ARRAY['read', 'write', 'admin', 'package:read', 'package:publish', 'package:admin']::text[]"
            roles = "IN ('owner', 'admin', 'member')"
        case .packagePublish:
            levels = "IN ('publish', 'admin')"
            scopes = "ARRAY['write', 'admin', 'package:publish', 'package:admin']::text[]"
            roles = "IN ('owner', 'admin', 'member')"
        case .packageAdmin:
            levels = "IN ('admin')"
            scopes = "ARRAY['admin', 'package:admin']::text[]"
            roles = "IN ('owner', 'admin')"
        default: return "FALSE"
        }
        guard now.timeIntervalSince1970.isFinite else { return "FALSE" }
        let organizationID = principal.organizationID
        let humanGrant: SQLQueryString = """
        m.role \(roles) AND (m.role IN ('owner', 'admin') OR EXISTS (
            SELECT 1 FROM package_grants g
            WHERE g.organization_id = \(bind: organizationID) AND g.package_id = p.id AND g.permission \(levels)
            AND (g.membership_id = m.id OR EXISTS (
                SELECT 1 FROM team_memberships tm WHERE tm.organization_id = g.organization_id
                AND tm.membership_id = m.id AND tm.team_id = g.team_id
            ))
        ))
        """
        let subject: SQLQueryString
        switch principal {
        case let .user(userID, _):
            subject = """
            EXISTS (SELECT 1 FROM memberships m WHERE m.user_id = \(bind: userID)
                AND m.organization_id = \(bind: organizationID) AND \(humanGrant))
            """
        case let .token(tokenID, _):
            subject = """
            EXISTS (SELECT 1 FROM tokens t JOIN token_package_access c ON c.token_id = t.id
                AND c.organization_id = t.organization_id
                WHERE t.id = \(bind: tokenID) AND t.organization_id = \(bind: organizationID)
                AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at > \(bind: now))
                AND string_to_array(t.scopes, ',') && \(scopes)
                AND c.package_id = p.id AND c.permission \(levels)
                AND (t.user_id IS NULL OR EXISTS (SELECT 1 FROM memberships m
                    WHERE m.user_id = t.user_id AND m.organization_id = t.organization_id AND \(humanGrant))))
            """
        case let .serviceCredential(credentialID, _):
            subject = """
            EXISTS (SELECT 1 FROM service_account_credentials c
                JOIN service_accounts a ON a.id = c.service_account_id AND a.organization_id = c.organization_id
                JOIN service_credential_package_access cap ON cap.credential_id = c.id AND cap.organization_id = c.organization_id
                JOIN package_grants g ON g.service_account_id = a.id AND g.organization_id = a.organization_id
                    AND g.package_id = cap.package_id
                WHERE c.id = \(bind: credentialID) AND c.organization_id = \(bind: organizationID)
                AND a.disabled_at IS NULL AND c.revoked_at IS NULL AND c.created_at <= \(bind: now) AND c.expires_at > \(bind: now)
                AND string_to_array(c.scopes, ',') && \(scopes)
                AND cap.package_id = p.id AND cap.permission \(levels) AND g.permission \(levels))
            """
        }
        return """
        EXISTS (SELECT 1 FROM scopes access_scope WHERE access_scope.id = p.scope_id
            AND access_scope.organization_id = \(bind: organizationID) AND \(subject))
        """
    }
}
