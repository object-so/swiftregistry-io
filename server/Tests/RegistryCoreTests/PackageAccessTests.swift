import Foundation
import Testing
@testable import RegistryCore

struct PackageAccessTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let digest = String(repeating: "a", count: 64)

    @Test("package grants never confer organization, mirror or legacy role actions")
    func packageOnlyActions() {
        for level in PackageAccessLevel.allCases {
            for action in [TokenScope.orgRead, .orgAdmin, .mirrorAdmin, .read, .write, .admin] {
                #expect(!level.allows(action))
            }
        }
        #expect(PackageAccessLevel.admin.allows(.packageAdmin))
        #expect(PackageAccessLevel.admin.includes(.publish))
        #expect(PackageAccessLevel.publish.includes(.read))
        #expect(!PackageAccessLevel.read.includes(.publish))
        #expect(!PackageAccessLevel.publish.includes(.admin))
    }

    @Test("package access migration follows Team and membership tenant keys")
    func migrationOrder() throws {
        let migrations = RegistryPersistence.migrations()
        let teams = try #require(migrations.firstIndex { $0 is CreateTeams })
        let access = try #require(migrations.firstIndex { $0 is CreatePackageAccess })
        #expect(teams < access)
    }

    @Test("a package grant selects one principal without constructing a new organization role")
    func subjects() {
        for subject in [PackageGrantSubject.member(UUID()), .team(UUID()), .serviceAccount(UUID())] {
            let grant = PackageGrant(organizationID: UUID(), scopeID: UUID(), packageID: UUID(), subject: subject, permission: .publish)
            #expect(grant.subject == subject)
        }
        let invalid = PackageGrant(organizationID: UUID(), scopeID: UUID(), packageID: UUID(), subject: .member(UUID()), permission: .read)
        invalid.$team.id = UUID()
        #expect(invalid.subject == nil)
    }

    @Test("service accounts retain independent organization and creator identifiers")
    func ownership() throws {
        let org = UUID(), issuer = UUID()
        let account = try ServiceAccount(organizationID: org, name: "Release automation", createdBy: issuer)
        #expect(account.$organization.id == org)
        #expect(account.$creator.id == issuer)
        #expect(account.disabledAt == nil)
        for name in ["", " ", " Leading", "Trailing ", "Bad\nName", String(repeating: "x", count: 101)] {
            #expect(throws: ServiceAccountError.invalidName) { try ServiceAccount(organizationID: org, name: name) }
        }
    }

    @Test("service credentials have bounded lifetimes and only canonical package scopes")
    func credentialBounds() throws {
        let credential = try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest,
                                                       scopes: [.packageRead, .packageRead], issuedAt: now)
        #expect(credential.expiresAt.timeIntervalSince(now) == ServiceCredentialPolicy.defaultLifetime)
        #expect(credential.scopes == [.packageRead])
        #expect(String(describing: credential) == "ServiceAccountCredential([REDACTED])")
        #expect(!String(reflecting: credential).contains(digest))
        #expect(throws: Never.self) {
            try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest,
                                         scopes: [.packagePublish], issuedAt: now, expiresAt: now.addingTimeInterval(ServiceCredentialPolicy.maximumLifetime))
        }
        for lifetime in [-1.0, 0, ServiceCredentialPolicy.maximumLifetime + 1] {
            #expect(throws: ServiceAccountError.invalidLifetime) {
                try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest,
                                             scopes: [.packageRead], issuedAt: now, expiresAt: now.addingTimeInterval(lifetime))
            }
        }
        let invalidScopes: [[TokenScope]] = [[], [.admin], [.write], [.read], [.orgAdmin], [.mirrorAdmin], [.packageRead, .orgRead]]
        for scopes in invalidScopes {
            #expect(throws: ServiceAccountError.invalidScopes) {
                try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest, scopes: scopes, issuedAt: now)
            }
        }
    }

    @Test("corrupt stored scopes fail closed instead of silently retaining a known subset")
    func corruptScopes() throws {
        let credential = try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest, scopes: [.packageRead], issuedAt: now)
        for value in ["", "package:read,", ",package:read", "package:read,unknown", "package:read,org:admin", "read"] {
            credential.scopesRaw = value
            #expect(credential.scopes.isEmpty)
        }
    }

    @Test("plaintext hashes and non-finite clocks cannot enter service credential records")
    func invalidCredentialMaterial() {
        for value in ["", "plaintext-fixture", String(repeating: "A", count: 64), String(repeating: "a", count: 63), String(repeating: "a", count: 63) + "a\u{FE0F}"] {
            #expect(throws: ServiceAccountError.invalidHash) {
                try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: value, scopes: [.packageRead], issuedAt: now)
            }
        }
        for instant in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: -.infinity)] {
            #expect(throws: ServiceAccountError.invalidLifetime) {
                try ServiceAccountCredential(organizationID: UUID(), serviceAccountID: UUID(), tokenHash: digest, scopes: [.packageRead], issuedAt: instant)
            }
        }
    }
}
