import Fluent
import FluentPostgresDriver
import Foundation
import PostgresNIO
@testable import RegistryCore
import SQLKit
import Vapor
import VaporTesting
import XCTest
@testable import RegistryAPI

final class PackageAccessDBTests: XCTestCase {
    private struct Fixture {
        let a: UUID, b: UUID, user: UUID, memberA: UUID, memberB: UUID
        let scopeA: UUID, scopeB: UUID, packageA: UUID, packageB: UUID, teamA: UUID, teamB: UUID
    }

    private func withDB(_ body: (Application, any SQLDatabase) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Package access PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            try await body(app, XCTUnwrap(app.db as? any SQLDatabase))
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch {
            if let code = (error as? PSQLError)?.serverInfo?[.sqlState] { print("PackageAccessFixtureSQLState:" + code) }
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
    }

    func testTokenIssuanceRechecksCurrentIssuerBeforePersisting() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let parent = try Token(organizationID: f.b, userID: f.user, name: "Issuer",
                                   tokenHash: String(repeating: "a", count: 64), scopes: [.orgAdmin, .packageRead])
            try await parent.create(on: app.db)
            let parentID = try parent.requireID()
            let identity = PublishIdentity(tokenID: parentID, userID: f.user, organizationID: f.b,
                                           actorLabel: "Issuer", scopes: [.orgAdmin, .packageRead])
            let store = FluentTokenStore(database: app.db, identity: identity)
            _ = try await store.create(NewTokenRecord(organizationID: f.b, name: "Valid",
                tokenHash: String(repeating: "b", count: 64), scopes: [.packageRead], expiresAt: nil))
            for (index, state) in ["revoked", "expired", "scope-reduced", "role-reduced", "user-mismatch", "missing"].enumerated() {
                parent.revokedAt = nil; parent.expiresAt = nil; parent.scopes = [.orgAdmin, .packageRead]
                parent.$user.id = f.user
                let savedMembership = try await Membership.find(f.memberB, on: app.db)
                let membership = try XCTUnwrap(savedMembership)
                membership.role = .owner
                switch state {
                case "revoked": parent.revokedAt = Date()
                case "expired": parent.expiresAt = Date().addingTimeInterval(-1)
                case "scope-reduced": parent.scopes = [.orgAdmin]
                case "role-reduced": membership.role = .admin
                case "user-mismatch": parent.$user.id = nil
                default: break
                }
                try await membership.update(on: app.db)
                try await parent.update(on: app.db)
                if state == "missing" { try await parent.delete(on: app.db) }
                do {
                    _ = try await store.create(NewTokenRecord(organizationID: f.b, name: "Rejected-\(state)",
                        tokenHash: String(repeating: String(index + 1), count: 64), scopes: [.packageRead], expiresAt: nil))
                    XCTFail("Stale issuer must not mint a credential: \(state)")
                } catch { XCTAssertEqual(error as? TokenStoreError, .notFound) }
            }
            let children = try await Token.query(on: app.db).filter(\.$name != "Issuer").all()
            XCTAssertEqual(children.map(\.name), ["Valid"])
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "token.issued").count()
            XCTAssertEqual(events, 1)
            // Narrowing migration reverts cannot retain canonical-scope fixture tokens.
            try await Token.query(on: app.db).filter(\.$organization.$id == f.b).delete()
        }
    }

    func testSessionTokenIssuancePersistsOnlySelectedPackageCapabilities() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            configureOrgStore(app)
            try self.installPackageManagement(app, caller: f.user)
            let capture = IssuedCredentialCapture()
            try await app.test(.POST, "api/orgs/\(f.b)/tokens", beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json
                request.body.writeString("""
                {"name":"Selected package","scopes":["org:admin","package:admin"],"packages":[{"packageID":"\(f.packageB)","permission":"read"}]}
                """)
            }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .created)
                if response.status == .created {
                    let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
                    if let token = data?["token"] as? String, let id = (data?["id"] as? String).flatMap(UUID.init(uuidString:)) {
                        await capture.record(token: token, id: id)
                    }
                }
            })
            let result = await capture.result()
            let (plaintext, id) = try XCTUnwrap(result)
            let caps = try await TokenPackageAccess.query(on: app.db).filter(\.$token.$id == id).all()
            XCTAssertEqual(caps.count, 1, "Selected package capabilities must be persisted")
            XCTAssertEqual(caps.first?.$package.id, f.packageB); XCTAssertEqual(caps.first?.permission, .read)
            try await self.expectAccess(app, .token(tokenID: id, organizationID: f.b), f.packageB, .packageRead, true)
            try await self.expectAccess(app, .token(tokenID: id, organizationID: f.b), f.packageB, .packagePublish, false)
            try await self.expectAccess(app, .token(tokenID: id, organizationID: f.b), f.packageA, .packageRead, false)
            let future = RegistryCore.Package(scopeID: f.scopeB, name: try PackageName("future"))
            try await future.create(on: app.db)
            try await self.expectAccess(app, .token(tokenID: id, organizationID: f.b), future.requireID(), .packageRead, false)
            try await app.test(.GET, "api/orgs/\(f.b)/tokens", beforeRequest: SigningRouteTests.session) { response async throws in
                XCTAssertEqual(response.status, .ok)
                XCTAssertFalse(response.body.string.contains(plaintext))
                let rows = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [[String: Any]]
                let selected = rows?.first { ($0["id"] as? String)?.lowercased() == id.uuidString.lowercased() }
                XCTAssertEqual((selected?["packages"] as? [[String: Any]])?.count, 1)
            }
            try await Token.query(on: app.db).filter(\.$organization.$id == f.b).delete()
        }
    }

    func testBearerTokenDelegationCannotExpandPackageCapabilities() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let parent = try Token(organizationID: f.b, name: "Parent", tokenHash: String(repeating: "a", count: 64),
                                   scopes: [.orgAdmin, .packageAdmin])
            try await parent.create(on: app.db)
            let parentID = try parent.requireID()
            try await TokenPackageAccess(organizationID: f.b, scopeID: f.scopeB, packageID: f.packageB,
                                         tokenID: parentID, permission: .read).create(on: app.db)
            let identity = PublishIdentity(tokenID: parentID, organizationID: f.b, scopes: [.orgAdmin, .packageAdmin])
            let store = FluentTokenStore(database: app.db, identity: identity)
            let selected = TokenPackageCapability(packageID: f.packageB, permission: .read)
            let child = try await store.create(NewTokenRecord(organizationID: f.b, name: "Child",
                tokenHash: String(repeating: "b", count: 64), scopes: [.packageAdmin], expiresAt: nil, packages: [selected]))
            XCTAssertEqual(child.packages, [selected])
            try await self.expectAccess(app, .token(tokenID: child.id, organizationID: f.b), f.packageB, .packageRead, true)
            try await self.expectAccess(app, .token(tokenID: child.id, organizationID: f.b), f.packageB, .packagePublish, false)
            let inputs: [[TokenPackageCapability]] = [
                [.init(packageID: f.packageB, permission: .publish)],
                [.init(packageID: f.packageA, permission: .read)],
                [.init(packageID: UUID(), permission: .read)],
                [selected, selected],
                Array(repeating: selected, count: 129),
            ]
            for (index, packages) in inputs.enumerated() {
                do {
                    _ = try await store.create(NewTokenRecord(organizationID: f.b, name: "Rejected",
                        tokenHash: String(repeating: String(index + 1), count: 64), scopes: [.packageAdmin], expiresAt: nil, packages: packages))
                    XCTFail("A delegated token cannot exceed the parent's current package cap")
                } catch { XCTAssertEqual(error as? TokenStoreError, .invalidCapabilities) }
            }
            try await TokenPackageAccess.query(on: app.db).filter(\.$token.$id == parentID).delete()
            do {
                _ = try await store.create(NewTokenRecord(organizationID: f.b, name: "After cap removal",
                    tokenHash: String(repeating: "c", count: 64), scopes: [.packageRead], expiresAt: nil, packages: [selected]))
                XCTFail("Current parent cap must be rechecked")
            } catch { XCTAssertEqual(error as? TokenStoreError, .invalidCapabilities) }
            let noSelection = try await store.create(NewTokenRecord(organizationID: f.b, name: "No selection",
                tokenHash: String(repeating: "d", count: 64), scopes: [.packageAdmin], expiresAt: nil))
            XCTAssertTrue(noSelection.packages.isEmpty)
            try await self.expectAccess(app, .token(tokenID: noSelection.id, organizationID: f.b), f.packageB, .packageRead, false)
            let tokens = try await Token.query(on: app.db).filter(\.$organization.$id == f.b).count()
            XCTAssertEqual(tokens, 3, "Rejected token rows and caps must roll back")
            let listed = try await store.list(organizationID: f.b)
            XCTAssertEqual(listed.first { $0.id == child.id }?.packages, [selected])
            try await Token.query(on: app.db).filter(\.$organization.$id == f.b).delete()
        }
    }

    private enum TokenCapAuditFailure: Error { case injected }
    private struct RejectTokenIssueAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action == "token.issued" { throw TokenCapAuditFailure.injected }
            try await next.create(model, on: db)
        }
    }

    func testTokenPackageSelectionRejectsInvalidHTTPInputsAndRollsBackCapsWithRequiredAudit() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            configureOrgStore(app)
            try self.installPackageManagement(app, caller: f.user)
            let selected = TokenPackageCapability(packageID: f.packageB, permission: .read)
            let invalidSelections = [
                #"[{"packageID":"\#(f.packageA)","permission":"read"}]"#,
                #"[{"packageID":"\#(f.packageB)","permission":"publish"}]"#,
                #"[{"packageID":"\#(f.packageB)","permission":"read"},{"packageID":"\#(f.packageB)","permission":"read"}]"#,
                #"[{"packageID":"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF","permission":"read"}]"#,
            ]
            for selection in invalidSelections {
                try await app.test(.POST, "api/orgs/\(f.b)/tokens", beforeRequest: { request in
                    SigningRouteTests.session(&request); request.headers.contentType = .json
                    request.body.writeString(#"{"name":"Rejected","scopes":["package:read"],"packages":\#(selection)}"#)
                }, afterResponse: { response async in XCTAssertEqual(response.status, .unprocessableEntity) })
            }
            let store = FluentOrgStore(database: app.db)
            do {
                _ = try await store.createTokenAsOwner(org: f.b, caller: f.user, name: "Partial cap rollback",
                    tokenHash: String(repeating: "e", count: 64), scopes: [.packageRead], expiresAt: nil,
                    packages: [selected, .init(packageID: UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!, permission: .read)])
                XCTFail("A later invalid cap must roll back the token and earlier valid cap")
            } catch TokenStoreError.invalidCapabilities {}
            app.databases.middleware.use(RejectTokenIssueAudit())
            let auditedStore = FluentOrgStore(database: app.db)
            do {
                _ = try await auditedStore.createTokenAsOwner(org: f.b, caller: f.user, name: "Audit rollback",
                    tokenHash: String(repeating: "f", count: 64), scopes: [.packageRead], expiresAt: nil, packages: [selected])
                XCTFail("Cap issuance must require audit in the same transaction")
            } catch TokenCapAuditFailure.injected {}
            let tokens = try await Token.query(on: app.db).filter(\.$organization.$id == f.b).count()
            let caps = try await TokenPackageAccess.query(on: app.db).filter(\.$organization.$id == f.b).count()
            let audit = try await AuditEvent.query(on: app.db).filter(\.$action == "token.issued").count()
            XCTAssertEqual(tokens, 0); XCTAssertEqual(caps, 0); XCTAssertEqual(audit, 0)
        }
    }

    func testOrganizationPackageListUsesCurrentPrivateGrantsAndStableIDs() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let hidden = RegistryCore.Package(scopeID: f.scopeA, name: try PackageName("hidden"))
            let visible = RegistryCore.Package(scopeID: f.scopeA, name: try PackageName("public-kit"), visibility: .public)
            try await hidden.create(on: app.db); try await visible.create(on: app.db)
            let store = FluentOrgStore(database: app.db)
            var listed = try await store.listPackages(org: f.a, caller: f.user)
            XCTAssertEqual(listed.map(\.name), ["public-kit"], "Ungranted private packages must not appear in organization package list")
            let direct = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                      subject: .member(f.memberA), permission: .read)
            try await direct.create(on: app.db)
            listed = try await store.listPackages(org: f.a, caller: f.user)
            XCTAssertEqual(listed.map(\.name), ["kit", "public-kit"])
            try await direct.delete(on: app.db)
            listed = try await store.listPackages(org: f.a, caller: f.user)
            XCTAssertEqual(listed.map(\.name), ["public-kit"])
            let membership = TeamMembership(organizationID: f.a, teamID: f.teamA, membershipID: f.memberA)
            try await membership.create(on: app.db)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .team(f.teamA), permission: .read).create(on: app.db)
            listed = try await store.listPackages(org: f.a, caller: f.user)
            XCTAssertEqual(listed.map(\.name), ["kit", "public-kit"])
            configureOrgStore(app); try self.installPackageManagement(app, caller: f.user)
            try await app.test(.GET, "api/orgs/\(f.a)/packages", beforeRequest: SigningRouteTests.session) { response async throws in
                XCTAssertEqual(response.status, .ok)
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [[String: Any]])
                let item = rows.first { ($0["name"] as? String) == "kit" }
                XCTAssertEqual((item?["id"] as? String).flatMap(UUID.init(uuidString:)), f.packageA)
                XCTAssertFalse(rows.contains { ($0["name"] as? String) == "hidden" })
            }
            try await membership.delete(on: app.db)
            listed = try await store.listPackages(org: f.a, caller: f.user)
            XCTAssertEqual(listed.map(\.name), ["public-kit"])
            let memberRow = try await Membership.find(f.memberA, on: app.db)
            let member = try XCTUnwrap(memberRow)
            for role in [MembershipRole.admin, .owner] {
                member.role = role; try await member.update(on: app.db)
                listed = try await store.listPackages(org: f.a, caller: f.user)
                XCTAssertEqual(listed.map(\.name), ["hidden", "kit", "public-kit"])
            }
            try await member.delete(on: app.db)
            do { _ = try await store.listPackages(org: f.a, caller: f.user); XCTFail("Removed organization membership must deny the list") }
            catch OrgStoreError.notFound {}
        }
    }

    func testPrivateDashboardDetailPolicyAndSignatureRequireCurrentPackageReadAccess() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            try await Release(packageID: f.packageA, version: SemanticVersion("1.0.0")).create(on: app.db)
            let store = FluentSigningStore(database: app.db)
            configureSigningStore(app)
            try self.installPackageManagement(app, caller: f.user)
            let operations: [() async throws -> Void] = [
                { _ = try await store.packageDetail(org: f.a, caller: f.user, scope: "access-a", name: "kit") },
                { _ = try await store.signingPolicy(org: f.a, caller: f.user, scope: "access-a", name: "kit") },
                { _ = try await store.releaseSignature(org: f.a, caller: f.user, scope: "access-a", name: "kit", version: "1.0.0") },
            ]
            let base = "api/orgs/\(f.a)/packages/access-a/kit"
            let paths = [base, base + "/signing-policy", base + "/releases/1.0.0/signature"]
            func denied() async throws {
                for operation in operations {
                    do { try await operation(); XCTFail("Private dashboard reads must require a current package grant") }
                    catch let error as SigningStoreError { XCTAssertEqual(error, .notFound) }
                }
                for path in paths {
                    try await app.test(.GET, path, beforeRequest: SigningRouteTests.session) { response async in
                        XCTAssertEqual(response.status, .notFound)
                    }
                }
            }
            func allowed() async throws {
                for operation in operations { try await operation() }
                for path in paths {
                    try await app.test(.GET, path, beforeRequest: SigningRouteTests.session) { response async in
                        XCTAssertEqual(response.status, .ok)
                        XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                    }
                }
            }
            try await denied()
            let grant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                     subject: .member(f.memberA), permission: .read)
            try await grant.create(on: app.db)
            try await allowed()
            try await grant.delete(on: app.db)
            try await denied()
            try await sql.raw("UPDATE packages SET visibility = 'public' WHERE id = \(bind: f.packageA)").run()
            try await allowed()
            try await sql.raw("UPDATE packages SET visibility = 'private' WHERE id = \(bind: f.packageA)").run()
            let row = try await Membership.find(f.memberA, on: app.db)
            let member = try XCTUnwrap(row)
            for role in [MembershipRole.admin, .owner] {
                member.role = role; try await member.update(on: app.db)
                try await allowed()
            }
            try await member.delete(on: app.db)
            try await denied()
        }
    }

    func testCertificateUsageLinksHideUngrantedPrivatePackages() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), chain = try SigningTestCertificates.chain()
            let leaf = try XCTUnwrap(CertificateVerifier.certificates(encoded: Data(chain.first.utf8)).first)
            let signer = try SigningCertificate(certificate: leaf, kind: .publisherSignature) { _ in .active }
            let certificate = SigningCertificateRecord(organizationID: f.a, signer: signer, pem: chain.first)
            try await certificate.create(on: app.db)
            let release = Release(packageID: f.packageA, version: try SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            // Stored association fixture only; this test does not claim CMS verification.
            try await ReleaseSignatureRecord(releaseID: release.requireID(), format: "cms-1.0.0",
                archiveSignature: Data([1]), metadataSignature: nil, signer: signer).create(on: app.db)
            let store = FluentSigningStore(database: app.db, validation: .init(now: { SigningTestCertificates.time }))
            let id = try certificate.requireID()
            var responses = try await store.certificates(org: f.a, caller: f.user, id: id)
            XCTAssertEqual(responses.count, 1)
            XCTAssertEqual(responses.first?.signedReleases.count, 0, "Certificate usage must not reveal an ungranted private package")
            let grant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                     subject: .member(f.memberA), permission: .read)
            try await grant.create(on: app.db)
            responses = try await store.certificates(org: f.a, caller: f.user, id: id)
            XCTAssertEqual(responses.first?.signedReleases.count, 1)
            XCTAssertEqual(responses.first?.signedReleases.first?.name, "kit")
            try await grant.delete(on: app.db)
            responses = try await store.certificates(org: f.a, caller: f.user, id: id)
            XCTAssertEqual(responses.first?.signedReleases.count, 0)
        }
    }

    private func fixture(_ app: Application) async throws -> Fixture {
        let a = try Organization(name: "A", slug: "access-a"), b = try Organization(name: "B", slug: "access-b")
        try await a.create(on: app.db); try await b.create(on: app.db)
        let user = User(email: "package-access@example.invalid", name: "Fixture")
        try await user.create(on: app.db)
        let ma = Membership(userID: try user.requireID(), organizationID: try a.requireID(), role: .member)
        let mb = Membership(userID: try user.requireID(), organizationID: try b.requireID(), role: .owner)
        try await ma.create(on: app.db); try await mb.create(on: app.db)
        let sa = PackageScope(organizationID: try a.requireID(), scope: try Scope("access-a"))
        let sb = PackageScope(organizationID: try b.requireID(), scope: try Scope("access-b"))
        try await sa.create(on: app.db); try await sb.create(on: app.db)
        let pa = RegistryCore.Package(scopeID: try sa.requireID(), name: try PackageName("kit"))
        let pb = RegistryCore.Package(scopeID: try sb.requireID(), name: try PackageName("kit"))
        try await pa.create(on: app.db); try await pb.create(on: app.db)
        let ta = try Team(organizationID: a.requireID(), name: "Platform"), tb = try Team(organizationID: b.requireID(), name: "Platform")
        try await ta.create(on: app.db); try await tb.create(on: app.db)
        return try Fixture(a: a.requireID(), b: b.requireID(), user: user.requireID(), memberA: ma.requireID(), memberB: mb.requireID(),
                           scopeA: sa.requireID(), scopeB: sb.requireID(), packageA: pa.requireID(), packageB: pb.requireID(), teamA: ta.requireID(), teamB: tb.requireID())
    }

    private func rejects(_ code: String, _ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await operation(); XCTFail("Expected database constraint rejection", file: file, line: line) }
        catch { XCTAssertEqual((error as? PSQLError)?.serverInfo?[.sqlState], code, file: file, line: line) }
    }


    private func expectAccess(_ app: Application, _ principal: PackagePrincipal, _ packageID: UUID,
                              _ required: TokenScope, _ allowed: Bool, now: Date = Date(),
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let actual = try await PackageAuthorization(database: app.db).allows(principal, packageID: packageID, required: required, now: now)
        XCTAssertEqual(actual, allowed, file: file, line: line)
    }

    func testHumanPackageAuthorizationUnionsCurrentGrantsWithoutRaisingRoleOrTenant() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let human = PackagePrincipal.user(userID: f.user, organizationID: f.a)
            let owner = PackagePrincipal.user(userID: f.user, organizationID: f.b)
            try await self.expectAccess(app, human, f.packageA, .packageRead, false)
            try await self.expectAccess(app, owner, f.packageB, .packageAdmin, true)
            try await self.expectAccess(app, owner, f.packageA, .packageRead, false)
            try await self.expectAccess(app, owner, f.packageB, .orgAdmin, false)
            let otherTeam = try Team(organizationID: f.a, name: "Release")
            try await otherTeam.create(on: app.db)
            let secondID = try otherTeam.requireID()
            for id in [f.teamA, secondID] {
                try await TeamMembership(organizationID: f.a, teamID: id, membershipID: f.memberA).create(on: app.db)
                try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                       subject: .team(id), permission: .publish).create(on: app.db)
            }
            try await self.expectAccess(app, human, f.packageA, .packagePublish, true)
            try await PackageGrant.query(on: app.db).filter(\.$team.$id == f.teamA).delete()
            try await self.expectAccess(app, human, f.packageA, .packagePublish, true)
            try await TeamMembership.query(on: app.db).filter(\.$team.$id == secondID).delete()
            try await self.expectAccess(app, human, f.packageA, .packageRead, false)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .member(f.memberA), permission: .admin).create(on: app.db)
            try await self.expectAccess(app, human, f.packageA, .packagePublish, true)
            try await self.expectAccess(app, human, f.packageA, .packageAdmin, false)
            try await Membership.query(on: app.db).filter(\.$id == f.memberA).delete()
            try await self.expectAccess(app, human, f.packageA, .packageRead, false)
            try await Membership(userID: f.user, organizationID: f.a, role: .member).create(on: app.db)
            try await self.expectAccess(app, human, f.packageA, .packageRead, false)
        }
    }

    func testTokenPackageAuthorizationIntersectsScopeCapAndCurrentHumanAccess() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let userToken = try Token(organizationID: f.a, userID: f.user, name: "Bound",
                                      tokenHash: String(repeating: "1", count: 64), scopes: [.admin])
            let orgToken = try Token(organizationID: f.a, name: "Independent",
                                     tokenHash: String(repeating: "2", count: 64), scopes: [.read])
            try await userToken.create(on: app.db); try await orgToken.create(on: app.db)
            let userID = try userToken.requireID(), tokenID = try orgToken.requireID()
            let userPrincipal = PackagePrincipal.token(tokenID: userID, organizationID: f.a)
            let orgPrincipal = PackagePrincipal.token(tokenID: tokenID, organizationID: f.a)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .member(f.memberA), permission: .admin).create(on: app.db)
            try await self.expectAccess(app, userPrincipal, f.packageA, .packageRead, false)
            for id in [userID, tokenID] {
                try await TokenPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                             tokenID: id, permission: .admin).create(on: app.db)
            }
            try await self.expectAccess(app, userPrincipal, f.packageA, .packagePublish, true)
            try await self.expectAccess(app, userPrincipal, f.packageA, .packageAdmin, false)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .packageRead, true)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .packagePublish, false)
            try await self.expectAccess(app, .token(tokenID: tokenID, organizationID: f.b), f.packageB, .packageRead, false)
            try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
            try await self.expectAccess(app, userPrincipal, f.packageA, .packageRead, false)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .packageRead, true)
            orgToken.expiresAt = Date().addingTimeInterval(-1); try await orgToken.update(on: app.db)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .packageRead, false)
            orgToken.expiresAt = nil; orgToken.revokedAt = Date(); try await orgToken.update(on: app.db)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .packageRead, false)
            try await self.expectAccess(app, orgPrincipal, f.packageA, .write, false)
        }
    }

    func testServicePackageAuthorizationRequiresActiveAccountCredentialGrantAndCap() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let account = try ServiceAccount(organizationID: f.a, name: "Automation", createdBy: f.user)
            try await account.create(on: app.db)
            let accountID = try account.requireID()
            let issued = Date().addingTimeInterval(-60)
            let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID, issuedBy: f.user,
                tokenHash: String(repeating: "3", count: 64), scopes: [.packageRead], issuedAt: issued)
            try await credential.create(on: app.db)
            let credentialID = try credential.requireID()
            let principal = PackagePrincipal.serviceCredential(credentialID: credentialID, organizationID: f.a)
            let grant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                     subject: .serviceAccount(accountID), permission: .publish)
            let cap = ServiceCredentialPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                                       credentialID: credentialID, permission: .admin)
            try await grant.create(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false)
            try await cap.create(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, true)
            try await self.expectAccess(app, principal, f.packageA, .packagePublish, false)
            credential.scopesRaw = TokenScope.packagePublish.rawValue; try await credential.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packagePublish, true)
            try await Membership.query(on: app.db).filter(\.$id == f.memberA).delete()
            try await self.expectAccess(app, principal, f.packageA, .packagePublish, true)
            grant.permission = .read; try await grant.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packagePublish, false)
            grant.permission = .publish; try await grant.update(on: app.db)
            cap.permission = .read; try await cap.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packagePublish, false)
            cap.permission = .admin; try await cap.update(on: app.db)
            account.disabledAt = Date(); try await account.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false)
            account.disabledAt = nil; try await account.update(on: app.db)
            credential.revokedAt = Date(); try await credential.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false)
            credential.revokedAt = nil; try await credential.update(on: app.db)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false, now: credential.expiresAt)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false, now: issued.addingTimeInterval(-1))
            try await self.expectAccess(app, principal, f.packageB, .packageRead, false)
            try await self.expectAccess(app, .serviceCredential(credentialID: credentialID, organizationID: f.b), f.packageB, .packageRead, false)
            try await self.expectAccess(app, principal, f.packageA, .orgRead, false)
            try await self.expectAccess(app, principal, f.packageA, .packageRead, false, now: Date(timeIntervalSince1970: .infinity))
        }
    }


    func testPrivateReadSurfacesRecheckGrantsAndPreservePublicAnonymousRead() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            let release = Release(packageID: f.packageA, version: try SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            let releaseID = try release.requireID()
            try await ManifestDocument(releaseID: releaseID, filename: "Package.swift", content: "// swift-tools-version: 6.0", isDefault: true).create(on: app.db)
            try await Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: String(repeating: "0", count: 64),
                               byteSize: 10, storageKey: "fixture/package.zip").create(on: app.db)
            let repository = "https://github.com/fixture/access-kit"
            try await RepositoryMapping(packageID: f.packageA, repositoryURL: try RepositoryURL(repository)).create(on: app.db)
            let query = FluentPackageQuery(database: app.db)
            let authorization = ReadAuthorization(principal: .user(userID: f.user, organizationID: f.a))
            let operations: [(RegistryReadError, () async throws -> Void)] = [
                (.packageNotFound, { _ = try await query.listReleases(scope: "access-a", name: "kit", authorization: authorization) }),
                (.packageNotFound, { _ = try await query.release(scope: "access-a", name: "kit", version: "1.0.0", authorization: authorization) }),
                (.packageNotFound, { _ = try await query.manifests(scope: "access-a", name: "kit", version: "1.0.0", authorization: authorization) }),
                (.packageNotFound, { _ = try await query.sourceArchive(scope: "access-a", name: "kit", version: "1.0.0", authorization: authorization) }),
                (.identifierNotFound, { _ = try await query.findIdentifiers(url: repository, authorization: authorization) })
            ]
            for (expected, operation) in operations {
                do { try await operation(); XCTFail("Private read must be hidden without a grant") }
                catch let error as RegistryReadError { XCTAssertEqual(error, expected) }
            }
            let grant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                     subject: .member(f.memberA), permission: .read)
            try await grant.create(on: app.db)
            for (_, operation) in operations { try await operation() }
            try await grant.delete(on: app.db)
            for (expected, operation) in operations {
                do { try await operation(); XCTFail("Private read must recheck a revoked grant") }
                catch let error as RegistryReadError { XCTAssertEqual(error, expected) }
            }
            try await sql.raw("UPDATE packages SET visibility = 'public' WHERE id = \(bind: f.packageA)").run()
            _ = try await query.listReleases(scope: "access-a", name: "kit", authorization: .anonymous)
            _ = try await query.release(scope: "access-a", name: "kit", version: "1.0.0", authorization: .anonymous)
            _ = try await query.manifests(scope: "access-a", name: "kit", version: "1.0.0", authorization: .anonymous)
            _ = try await query.sourceArchive(scope: "access-a", name: "kit", version: "1.0.0", authorization: .anonymous)
            _ = try await query.findIdentifiers(url: repository, authorization: .anonymous)
        }
    }

    func testSearchCountsAndPaginationApplyCurrentPackageAuthorizationBeforeResults() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            try await sql.raw("UPDATE packages SET visibility = 'public' WHERE id = \(bind: f.packageB)").run()
            let principal = PackagePrincipal.user(userID: f.user, organizationID: f.a)
            let searcher = FluentPackageSearch(database: app.db)
            let query = try SearchQuery.parse("kit")
            let initial = try await searcher.search(query, authorizedOrgIDs: [f.a, f.b], principal: principal, limit: 1, offset: 0)
            XCTAssertEqual(initial.total, 1); XCTAssertEqual(initial.results.map(\.scope), ["access-b"])
            let grant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                     subject: .member(f.memberA), permission: .read)
            try await grant.create(on: app.db)
            let first = try await searcher.search(query, principal: principal, limit: 1, offset: 0)
            let second = try await searcher.search(query, principal: principal, limit: 1, offset: 1)
            XCTAssertEqual(first.total, 2); XCTAssertEqual(second.total, 2)
            XCTAssertEqual(first.results.map(\.scope), ["access-a"]); XCTAssertEqual(second.results.map(\.scope), ["access-b"])
            try await grant.delete(on: app.db)
            let after = try await searcher.search(query, principal: principal, limit: 1, offset: 1)
            XCTAssertEqual(after.total, 1); XCTAssertTrue(after.results.isEmpty)
            let anonymous = try await searcher.search(query, limit: 20, offset: 0)
            XCTAssertEqual(anonymous.total, 1); XCTAssertEqual(anonymous.results.map(\.scope), ["access-b"])
        }
    }


    func testServiceCredentialAuthenticationKeepsItsOwnIdentityAndCurrentState() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let hasher = try TokenHasher(pepper: "fixture-pepper")
            let material = hasher.generateServiceCredential()
            let account = try ServiceAccount(organizationID: f.a, name: "Authentication", createdBy: f.user)
            try await account.create(on: app.db)
            let accountID = try account.requireID(), issued = Date().addingTimeInterval(-60)
            let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID, issuedBy: f.user,
                tokenHash: material.hash, scopes: [.packagePublish], issuedAt: issued)
            try await credential.create(on: app.db)
            let credentialID = try credential.requireID()
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: hasher, envToken: nil)
            XCTAssertNil(PublishIdentity(organizationID: f.a, serviceAccountID: accountID, scopes: [.packageRead]).packagePrincipal)
            XCTAssertNil(PublishIdentity(tokenID: UUID(), organizationID: f.a, serviceAccountID: accountID,
                                         serviceCredentialID: credentialID, scopes: [.packageRead]).packagePrincipal)
            XCTAssertNil(PublishIdentity(userID: f.user, organizationID: f.a, serviceAccountID: accountID,
                                         serviceCredentialID: credentialID, scopes: [.packageRead]).packagePrincipal)
            let normal = hasher.generate()
            let normalToken = try Token(organizationID: f.a, name: "Normal", tokenHash: normal.hash, scopes: [.read])
            try await normalToken.create(on: app.db)
            let normalIdentity = try await authenticator.authenticate(bearer: normal.plaintext, clientIP: nil)
            XCTAssertNil(normalIdentity.serviceAccountID); XCTAssertNil(normalIdentity.serviceCredentialID)
            guard case let .token(normalID, normalOrg)? = normalIdentity.packagePrincipal else { return XCTFail("Expected Token principal") }
            XCTAssertEqual(normalID, try normalToken.requireID()); XCTAssertEqual(normalOrg, f.a)
            let identity = try await authenticator.authenticate(bearer: material.plaintext, clientIP: "127.0.0.1")
            XCTAssertEqual(identity.serviceAccountID, accountID); XCTAssertEqual(identity.serviceCredentialID, credentialID)
            XCTAssertEqual(identity.organizationID, f.a); XCTAssertEqual(identity.organizationLabel, "access-a")
            XCTAssertNil(identity.userID); XCTAssertNil(identity.tokenID)
            XCTAssertEqual(identity.scopes, [.packagePublish])
            XCTAssertEqual(identity.actorLabel, "service-account:\(accountID.uuidString):credential-id:\(credentialID.uuidString)")
            let actorLabel = try XCTUnwrap(identity.actorLabel)
            XCTAssertEqual(LogRedactor().redactAuditPayload(actorLabel), actorLabel)
            XCTAssertEqual(LogRedactor().redact(actorLabel), actorLabel)
            guard case let .serviceCredential(id, org)? = identity.packagePrincipal else { return XCTFail("Expected service principal") }
            XCTAssertEqual(id, credentialID); XCTAssertEqual(org, f.a)
            try await self.expectAccess(app, .serviceCredential(credentialID: id, organizationID: org), f.packageA, .packageRead, false)
            let storedRow = try await ServiceAccountCredential.find(credentialID, on: app.db)
            let stored = try XCTUnwrap(storedRow)
            XCTAssertNotNil(stored.lastUsedAt); XCTAssertEqual(stored.lastUsedIP, "127.0.0.1")
            try await User.query(on: app.db).filter(\.$id == f.user).delete()
            _ = try await authenticator.authenticate(bearer: material.plaintext, clientIP: nil)
            func rejects(_ expected: AuthError, _ plaintext: String? = nil) async throws {
                do { _ = try await authenticator.authenticate(bearer: plaintext ?? material.plaintext, clientIP: nil); XCTFail("Expected authentication rejection") }
                catch let error as AuthError { XCTAssertEqual(error, expected) }
            }
            account.disabledAt = Date(); try await account.update(on: app.db)
            try await rejects(.invalidToken)
            account.disabledAt = nil; try await account.update(on: app.db)
            credential.revokedAt = Date(); try await credential.update(on: app.db)
            try await rejects(.invalidToken)
            credential.revokedAt = nil; credential.expiresAt = issued.addingTimeInterval(30); try await credential.update(on: app.db)
            try await rejects(.expired)
            try await rejects(.invalidToken, "swr_sa_short")
            try await rejects(.invalidToken, hasher.generateServiceCredential().plaintext)
        }
    }


    func testRegistryRequestsRequireCurrentPackageGrantsForBearerAndBasicCredentials() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            let hasher = try TokenHasher(pepper: "request-fixture-pepper")
            let normal = hasher.generate(), service = hasher.generateServiceCredential()
            let token = try Token(organizationID: f.a, userID: f.user, name: "Request",
                                  tokenHash: normal.hash, scopes: [.read])
            try await token.create(on: app.db)
            let account = try ServiceAccount(organizationID: f.a, name: "Request automation", createdBy: f.user)
            try await account.create(on: app.db)
            let accountID = try account.requireID()
            let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID,
                tokenHash: service.hash, scopes: [.packageRead])
            try await credential.create(on: app.db)
            let credentialID = try credential.requireID(), tokenID = try token.requireID()
            let release = Release(packageID: f.packageA, version: try SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            try await ManifestDocument(releaseID: release.requireID(), filename: "Package.swift",
                                       content: "// swift-tools-version: 6.0", isDefault: true).create(on: app.db)
            try await Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: String(repeating: "a", count: 64),
                byteSize: 3, storageKey: "registry-request-fixture.zip").create(on: app.db)
            let repository = "https://github.com/fixture/request-kit"
            try await RepositoryMapping(packageID: f.packageA, repositoryURL: try RepositoryURL(repository)).create(on: app.db)
            let memberGrant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                           subject: .member(f.memberA), permission: .read)
            let serviceGrant = PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                            subject: .serviceAccount(accountID), permission: .read)
            try await memberGrant.create(on: app.db); try await serviceGrant.create(on: app.db)
            try await sql.raw("UPDATE packages SET visibility = 'public' WHERE id = \(bind: f.packageB)").run()
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            app.packageQueryFactory = { FluentPackageQuery(database: $0.db) }
            app.publishAuthenticatorFactory = { PublishTokenAuthenticator(db: $0.db, hasher: hasher, envToken: nil) }
            configureAuditLog(app, redactor: .init())
            let read = RegistryRouting.group(app).grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
            try read.register(collection: PackageController()); try read.register(collection: ManifestController())
            try read.register(collection: IdentifiersController()); try read.register(collection: SearchController())
            let encoded = try XCTUnwrap(repository.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
            let summary = "access-a/kit/1.0.0?include=supply-chain"
            let paths = ["access-a/kit", "access-a/kit/1.0.0", summary, "access-a/kit/1.0.0/Package.swift", "identifiers?url=" + encoded]
            func verify(_ expected: HTTPResponseStatus, _ total: Int) async throws {
                for plaintext in [normal.plaintext, service.plaintext] {
                    for basic in [false, true] {
                        var headers: HTTPHeaders = ["Accept": "*/*"]
                        if basic { headers.basicAuthorization = .init(username: "token", password: plaintext) }
                        else { headers.bearerAuthorization = .init(token: plaintext) }
                        for path in paths {
                            try await app.test(.GET, path, headers: headers) { response async throws in
                                XCTAssertEqual(response.status, expected, path)
                                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                                if expected == .ok, path == summary {
                                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
                                    let evidence = try XCTUnwrap(body["supplyChain"] as? [String: Any])
                                    XCTAssertEqual(evidence["provenanceVerified"] as? Bool, false)
                                    XCTAssertEqual(evidence["sbomLinked"] as? Bool, false)
                                    XCTAssertNil(evidence["policyEvaluation"])
                                }
                            }
                        }
                        try await app.test(.GET, "search?q=kit&limit=1&offset=1", headers: headers) { response async throws in
                            XCTAssertEqual(response.status, .ok)
                            let body = try response.content.decode(SearchBody.self)
                            XCTAssertEqual(body.total, total)
                            XCTAssertEqual(body.results.count, total > 1 ? 1 : 0)
                        }
                    }
                }
            }
            try await verify(.notFound, 1)
            try await TokenPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                         tokenID: tokenID, permission: .read).create(on: app.db)
            try await ServiceCredentialPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                                       credentialID: credentialID, permission: .read).create(on: app.db)
            try await verify(.ok, 2)
            try await memberGrant.delete(on: app.db); try await serviceGrant.delete(on: app.db)
            try await verify(.notFound, 1)
            let serviceDenied = try await sql.raw("SELECT actor_user_id, actor_label FROM audit_events WHERE action = 'package.read.denied' AND actor_label LIKE 'service-account:%'").all()
            XCTAssertFalse(serviceDenied.isEmpty)
            for row in serviceDenied {
                XCTAssertTrue(try row.decodeNil(column: "actor_user_id"))
                let label = try row.decode(column: "actor_label", as: String.self)
                XCTAssertTrue(label.contains(credentialID.uuidString), "service credential UUID must survive audit redaction")
                XCTAssertTrue(label.contains(accountID.uuidString))
            }
        }
    }


    private actor UploadCounter {
        var count = 0
        func record() { count += 1 }
        func value() -> Int { count }
    }

    private func publisher(_ app: Application, _ f: Fixture, cap: Bool = true) async throws -> PublishIdentity {
        // Keep plan limits from masking the package authorization result.
        let existing = try await RegistryCore.Package.find(f.packageA, on: app.db)
        let package = try XCTUnwrap(existing)
        package.visibility = .public
        try await package.update(on: app.db)
        let owner = User(email: "publish-owner@example.invalid", name: "Owner")
        try await owner.create(on: app.db)
        try await Membership(userID: owner.requireID(), organizationID: f.a, role: .owner).create(on: app.db)
        let token = try Token(organizationID: f.a, userID: f.user, name: "Publisher",
                              tokenHash: String(repeating: "e", count: 64), scopes: [.write])
        try await token.create(on: app.db)
        try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                               subject: .member(f.memberA), permission: .publish).create(on: app.db)
        if cap {
            try await TokenPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                         tokenID: token.requireID(), permission: .publish).create(on: app.db)
        }
        return try PublishIdentity(tokenID: token.requireID(), userID: f.user, organizationID: f.a,
                                   actorLabel: "publisher-fixture", organizationLabel: "access-a", scopes: [.write])
    }

    private func publication(_ identity: PublishIdentity, name: String = "kit", version: String = "1.0.0") throws -> PublishInput {
        let coordinates = PublishCoordinates(scope: try Scope("access-a"), name: try PackageName(name), version: try SemanticVersion(version))
        let checksum = String(repeating: "f", count: 64)
        let manifest = ExtractedPackage(defaultManifest: ExtractedManifest(filename: "Package.swift",
            content: "// swift-tools-version: 6.0\n", swiftToolsVersion: nil, isDefault: true), versionedManifests: [])
        return PublishInput(coordinates: coordinates, identity: identity, checksum: checksum, byteSize: 10,
                            storageKey: PublishController.storageKey(coordinates, checksum: checksum),
                            manifests: manifest, visibility: .public)
    }

    func testPublicationWithoutPackageCapNeverUploadsOrPersists() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), counter = UploadCounter()
            let identity = try await self.publisher(app, f, cap: false)
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity)) { await counter.record() }
                XCTFail("Publication must require a package cap")
            } catch let error as PublishStoreError {
                guard case .scopeForbidden = error else { return XCTFail("Expected package authorization denial") }
            }
            let uploads = await counter.value(), releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(uploads, 0); XCTAssertEqual(releases, 0)
        }
    }

    func testPublicationRechecksGrantRevokedDuringUpload() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), counter = UploadCounter()
            let identity = try await self.publisher(app, f)
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity)) {
                    await counter.record()
                    try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
                }
                XCTFail("Grant revoked during upload must prevent publication")
            } catch let error as PublishStoreError {
                guard case .scopeForbidden = error else { return XCTFail("Expected current package authorization denial") }
            }
            let uploads = await counter.value(), releases = try await Release.query(on: app.db).count()
            let artifacts = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(uploads, 1); XCTAssertEqual(releases, 0); XCTAssertEqual(artifacts, 0)
        }
    }

    func testPublicationRechecksServiceAccountSuspensionDuringUpload() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), counter = UploadCounter()
            _ = try await self.publisher(app, f)
            let account = try ServiceAccount(organizationID: f.a, name: "Publication")
            try await account.create(on: app.db)
            let accountID = try account.requireID()
            let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID,
                tokenHash: String(repeating: "d", count: 64), scopes: [.packagePublish])
            try await credential.create(on: app.db)
            let credentialID = try credential.requireID()
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .serviceAccount(accountID), permission: .publish).create(on: app.db)
            try await ServiceCredentialPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                credentialID: credentialID, permission: .publish).create(on: app.db)
            let identity = PublishIdentity(organizationID: f.a, serviceAccountID: accountID, serviceCredentialID: credentialID,
                actorLabel: "service-account:\(accountID.uuidString):credential-id:\(credentialID.uuidString)",
                organizationLabel: "access-a", scopes: [.packagePublish])
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity)) {
                    await counter.record()
                    try await sql.raw("UPDATE service_accounts SET disabled_at = now() WHERE id = \(bind: accountID)").run()
                }
                XCTFail("Suspended service account must not publish")
            } catch {
                XCTAssertEqual(ProblemErrorMiddleware.problem(for: error, path: "/fixture").status, 401)
            }
            let uploads = await counter.value(), releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(uploads, 1); XCTAssertEqual(releases, 0)
        }
    }

    func testPublicationRequiresExplicitPackageBootstrapBeforeUploading() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), counter = UploadCounter()
            let identity = try await self.publisher(app, f)
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity, name: "unreserved")) { await counter.record() }
                XCTFail("Missing package must require explicit bootstrap")
            } catch let error as PublishStoreError {
                guard case .scopeForbidden = error else { return XCTFail("Expected unreserved package denial") }
            }
            let uploads = await counter.value()
            let packages = try await RegistryCore.Package.query(on: app.db).filter(\.$scope.$id == f.scopeA).count()
            XCTAssertEqual(uploads, 0); XCTAssertEqual(packages, 1)
        }
    }


    func testPublicationWithExplicitGrantsAndCapsPersistsHumanAndServiceActors() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let human = try await self.publisher(app, f)
            configureAuditLog(app, redactor: .init())
            let store = FluentPublishStore(database: app.db)
            try await store.publish(self.publication(human)) {}
            let account = try ServiceAccount(organizationID: f.a, name: "Authorized publication")
            try await account.create(on: app.db)
            let accountID = try account.requireID()
            let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID,
                tokenHash: String(repeating: "c", count: 64), scopes: [.packagePublish])
            try await credential.create(on: app.db)
            let credentialID = try credential.requireID()
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .serviceAccount(accountID), permission: .publish).create(on: app.db)
            try await ServiceCredentialPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                credentialID: credentialID, permission: .publish).create(on: app.db)
            let service = PublishIdentity(organizationID: f.a, serviceAccountID: accountID, serviceCredentialID: credentialID,
                actorLabel: "service-account:\(accountID.uuidString):credential-id:\(credentialID.uuidString)",
                organizationLabel: "access-a", scopes: [.packagePublish])
            try await store.publish(self.publication(service, version: "1.0.1")) {}
            let releases = try await Release.query(on: app.db).count(), artifacts = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(releases, 2); XCTAssertEqual(artifacts, 2)
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish").all()
            XCTAssertEqual(events.count, 2)
            let humanEvent = try XCTUnwrap(events.first { $0.subject.hasSuffix("@1.0.0") })
            let serviceEvent = try XCTUnwrap(events.first { $0.subject.hasSuffix("@1.0.1") })
            XCTAssertEqual(humanEvent.$actor.id, f.user)
            XCTAssertNil(serviceEvent.$actor.id); XCTAssertEqual(serviceEvent.actorLabel, service.actorLabel)
        }
    }

    func testQueuedInputPreservesServiceIDsAndDecodesLegacyTokenBindings() throws {
        let org = UUID(), user = UUID(), token = UUID(), account = UUID(), credential = UUID()
        let human = PublishIdentity(tokenID: token, userID: user, organizationID: org, actorLabel: "Legacy", scopes: [.write])
        let queued = try QueuedPublishInput(identity: human, metadata: nil, visibility: .private, signature: nil, archive: [1], clientIP: nil)
        let data = try JSONEncoder().encode(queued)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "serviceAccountID"); legacy.removeValue(forKey: "serviceCredentialID")
        let old = try JSONDecoder().decode(QueuedPublishInput.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(old.identity.tokenID, token); XCTAssertEqual(old.identity.userID, user)
        XCTAssertEqual(old.identity.organizationID, org); XCTAssertNil(old.identity.serviceCredentialID)
        let service = PublishIdentity(organizationID: org, serviceAccountID: account, serviceCredentialID: credential,
                                      actorLabel: "Service", scopes: [.packagePublish])
        let input = try QueuedPublishInput(identity: service, metadata: nil, visibility: .private, signature: nil, archive: [1], clientIP: nil)
        let restored = try JSONDecoder().decode(QueuedPublishInput.self, from: JSONEncoder().encode(input))
        XCTAssertEqual(restored.identity, service); XCTAssertNil(restored.identity.tokenID); XCTAssertNil(restored.identity.userID)
        let malformed = PublishIdentity(tokenID: token, organizationID: org, serviceAccountID: account,
                                        serviceCredentialID: credential, scopes: [.packagePublish])
        XCTAssertNil(malformed.packagePrincipal)
    }


    private actor PublicationGate {
        var locked = false
        var released = false
        func markLocked() { locked = true }
        func release() { released = true }
    }
    private enum PublicationConcurrencyError: Error { case deadline }

    private func waitForPublicationGate(_ gate: PublicationGate) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !(await gate.locked) {
            guard ContinuousClock.now < deadline else { throw PublicationConcurrencyError.deadline }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func observeOwnerLockWait(_ sql: any SQLDatabase, containing: String = "FROM memberships", minimumCount: Int = 1) async throws -> Bool {
        struct Waiting: Decodable { let count: Int }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            let row = try await sql.raw("""
                SELECT count(*)::int AS count FROM pg_stat_activity
                WHERE datname = current_database() AND wait_event_type = 'Lock'
                AND query LIKE \(bind: "%" + containing + "%")
                """).first(decoding: Waiting.self)
            if (row?.count ?? 0) >= minimumCount { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    func testPublicationWaitingForRevocationCommitObservesTheRevokedGrant() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), counter = UploadCounter(), gate = PublicationGate()
            let identity = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            let input = try self.publication(identity)
            let revocation = Task {
                try await app.db.transaction { tx in
                    try await PublishJobs.sql(tx).raw("SET LOCAL statement_timeout = '15000ms'").run()
                    _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: f.a, caller: owner)
                    try await PackageGrant.query(on: tx).filter(\.$membership.$id == f.memberA).delete()
                    await gate.markLocked()
                    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                    while !(await gate.released) {
                        guard ContinuousClock.now < deadline else { throw PublicationConcurrencyError.deadline }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            var publishing: Task<SigningPolicyEvaluation, any Error>?
            do {
                try await self.waitForPublicationGate(gate)
                publishing = Task {
                    try await FluentPublishStore(database: app.db).publish(input) { await counter.record() }
                }
                let observed = try await self.observeOwnerLockWait(sql)
                await gate.release(); try await revocation.value
                let pending = try XCTUnwrap(publishing)
                do { _ = try await pending.value; XCTFail("Committed revocation must prevent publication") }
                catch let error as PublishStoreError {
                    guard case .scopeForbidden = error else { return XCTFail("Expected revoked package grant") }
                }
                XCTAssertTrue(observed, "PostgreSQL must observe the publication waiting on the owner lock")
            } catch {
                await gate.release(); _ = try? await revocation.value
                if let publishing { _ = try? await publishing.value }
                throw error
            }
            let uploads = await counter.value(), count = try await Release.query(on: app.db).count()
            XCTAssertEqual(uploads, 1); XCTAssertEqual(count, 0)
        }
    }

    private struct PauseAuthorizedRelease: AsyncModelMiddleware {
        let gate: PublicationGate
        func create(model: Release, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            await gate.markLocked()
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while !(await gate.released) {
                guard ContinuousClock.now < deadline else { throw PublicationConcurrencyError.deadline }
                try await Task.sleep(for: .milliseconds(10))
            }
            try await next.create(model, on: db)
        }
    }

    func testRevocationWaitsForAuthorizedPublicationAndDeniesTheNextPublication() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), gate = PublicationGate(), counter = UploadCounter()
            let identity = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            let input = try self.publication(identity)
            app.databases.middleware.use(PauseAuthorizedRelease(gate: gate))
            let publishing = Task {
                try await FluentPublishStore(database: app.db).publish(input) { await counter.record() }
            }
            var revoking: Task<Void, any Error>?
            do {
                try await self.waitForPublicationGate(gate)
                revoking = Task {
                    try await app.db.transaction { tx in
                        try await PublishJobs.sql(tx).raw("SET LOCAL statement_timeout = '15000ms'").run()
                        _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: f.a, caller: owner)
                        try await PackageGrant.query(on: tx).filter(\.$membership.$id == f.memberA).delete()
                    }
                }
                let observed = try await self.observeOwnerLockWait(sql)
                await gate.release(); _ = try await publishing.value
                try await XCTUnwrap(revoking).value
                XCTAssertTrue(observed, "PostgreSQL must observe revocation waiting for publication")
            } catch {
                await gate.release(); _ = try? await publishing.value
                if let revoking { _ = try? await revoking.value }
                throw error
            }
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity, version: "1.0.1")) { await counter.record() }
                XCTFail("A request after revocation must be rejected before upload")
            } catch let error as PublishStoreError {
                guard case .scopeForbidden = error else { return XCTFail("Expected revoked package grant") }
            }
            let uploads = await counter.value(), count = try await Release.query(on: app.db).count()
            XCTAssertEqual(uploads, 1); XCTAssertEqual(count, 1)
        }
    }


    private func queuedPublication(_ app: Application, identity: PublishIdentity, bytes: [UInt8],
                                   version: String = "1.0.0") async throws -> (PublishJob, InMemoryArtifactStore) {
        let org = try XCTUnwrap(identity.organizationID), id = UUID(), now = Date()
        let input = try QueuedPublishInput(identity: identity, metadata: nil, visibility: .public,
                                           signature: nil, archive: bytes, clientIP: nil)
        let job = PublishJob()
        job.id = id; job.organizationID = org; job.actorID = identity.userID
        job.scope = "access-a"; job.name = "kit"; job.version = version; job.state = "queued"
        job.inputJSON = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        job.releaseURL = "https://registry.test/access-a/kit/" + version
        let key = "publish-staging/\(id.uuidString.lowercased()).zip"
        job.stagingKey = key; job.ready = true; job.attempts = 0
        job.availableAt = now; job.createdAt = now; job.updatedAt = now; job.expiresAt = now.addingTimeInterval(900)
        try await job.create(on: app.db)
        return (job, InMemoryArtifactStore(objects: [key: bytes]))
    }

    private func publicationArchive() -> [UInt8] {
        ZipArchive.make(files: [("Package.swift", Array("""
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "Fixture", targets: [])
        """.utf8))])
    }

    func testQueuedPublicationAfterActorDeletionFailsSafelyAndCleansStaging() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let identity = try await self.publisher(app, f)
            let owners = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).all()
            let owner = try XCTUnwrap(owners.first).$user.id
            try await Membership(userID: owner, organizationID: f.b, role: .owner).create(on: app.db)
            let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
            let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
            try await User.query(on: app.db).filter(\.$id == f.user).delete()
            configureAuditLog(app, redactor: .init())
            let worker = AsyncPublishJob(database: app.db, store: storage)
            try await app.db.transaction { try await worker.run($0) }
            do { try await worker.afterRun() }
            catch {
                if let code = (error as? PSQLError)?.serverInfo?[.sqlState] { print("QueuedActorFixtureSQLState:" + code) }
                XCTFail("Deleted actor must not prevent rejection audit and staging cleanup")
            }
            let current = try await PublishJob.find(id, on: app.db)
            XCTAssertEqual(current?.state, "failed"); XCTAssertNil(current?.lease); XCTAssertNil(current?.stagingKey)
            let problem = try XCTUnwrap(current?.problemJSON)
            XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 401)
            let bytes = await storage.stored(staging), writes = await storage.putCount
            XCTAssertNil(bytes); XCTAssertEqual(writes, 0)
            let opens = await storage.openCount
            XCTAssertEqual(opens, 0)
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish.rejected").all()
            XCTAssertEqual(events.count, 1); XCTAssertNil(events.first?.$actor.id)
            XCTAssertEqual(events.first?.actorLabel, identity.actorLabel)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
        }
    }


    private func servicePublisher(_ app: Application, _ f: Fixture) async throws -> (PublishIdentity, ServiceAccount, ServiceAccountCredential) {
        let account = try ServiceAccount(organizationID: f.a, name: "Queued automation")
        try await account.create(on: app.db)
        let accountID = try account.requireID()
        let credential = try ServiceAccountCredential(organizationID: f.a, serviceAccountID: accountID,
            tokenHash: String(repeating: "c", count: 64), scopes: [.packagePublish], issuedAt: Date().addingTimeInterval(-60))
        try await credential.create(on: app.db)
        let credentialID = try credential.requireID()
        try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                               subject: .serviceAccount(accountID), permission: .publish).create(on: app.db)
        try await ServiceCredentialPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
            credentialID: credentialID, permission: .publish).create(on: app.db)
        let identity = PublishIdentity(organizationID: f.a, serviceAccountID: accountID, serviceCredentialID: credentialID,
            actorLabel: "service-account:\(accountID.uuidString):credential-id:\(credentialID.uuidString)",
            organizationLabel: "access-a", scopes: [.packagePublish])
        return (identity, account, credential)
    }

    func testQueuedPublicationSucceedsWithCurrentHumanAndServicePackageAccess() async throws {
        for usesService in [false, true] {
            try await withDB { app, _ in
                let f = try await self.fixture(app)
                var identity = try await self.publisher(app, f)
                if usesService { identity = try await self.servicePublisher(app, f).0 }
                let version = usesService ? "1.0.1" : "1.0.0", archive = self.publicationArchive()
                let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: archive, version: version)
                let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
                configureAuditLog(app, redactor: .init())
                let worker = AsyncPublishJob(database: app.db, store: storage)
                try await app.db.transaction { try await worker.run($0) }
                try await worker.afterRun()
                let current = try await PublishJob.find(id, on: app.db)
                XCTAssertEqual(current?.state, "succeeded"); XCTAssertNil(current?.lease); XCTAssertNil(current?.stagingKey)
                let artifactRow = try await Artifact.query(on: app.db).first()
                let artifact = try XCTUnwrap(artifactRow)
                let stored = await storage.stored(artifact.storageKey), remainingStaging = await storage.stored(staging)
                let writes = await storage.putCount, opens = await storage.openCount
                XCTAssertEqual(stored, archive); XCTAssertNil(remainingStaging); XCTAssertEqual(writes, 1); XCTAssertEqual(opens, 1)
                XCTAssertEqual(artifact.checksum, SourceArchiveChecksum.sha256Hex(archive))
                let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish").all()
                XCTAssertEqual(events.count, 1); XCTAssertEqual(events.first?.$actor.id, identity.userID)
                XCTAssertEqual(events.first?.actorLabel, identity.actorLabel)
            }
        }
    }

    func testQueuedPublicationRechecksRevokedGrantAndKeepsSurvivingActorAudit() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let identity = try await self.publisher(app, f)
            let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
            let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
            try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
            configureAuditLog(app, redactor: .init())
            let worker = AsyncPublishJob(database: app.db, store: storage)
            try await app.db.transaction { try await worker.run($0) }
            try await worker.afterRun()
            let current = try await PublishJob.find(id, on: app.db)
            XCTAssertEqual(current?.state, "failed"); XCTAssertNil(current?.lease); XCTAssertNil(current?.stagingKey)
            let problem = try XCTUnwrap(current?.problemJSON)
            XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 403)
            let remaining = await storage.stored(staging), writes = await storage.putCount, opens = await storage.openCount
            XCTAssertNil(remaining); XCTAssertEqual(writes, 0); XCTAssertEqual(opens, 0)
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish.denied").all()
            XCTAssertEqual(events.count, 1); XCTAssertEqual(events.first?.$actor.id, f.user)
            XCTAssertEqual(events.first?.actorLabel, identity.actorLabel)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
        }
    }

    func testQueuedPublicationRejectsRevokedExpiredOrDisabledServiceCredentials() async throws {
        for state in ["revoked", "expired", "disabled"] {
            try await withDB { app, _ in
                let f = try await self.fixture(app)
                _ = try await self.publisher(app, f)
                let (identity, account, credential) = try await self.servicePublisher(app, f)
                let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
                let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
                switch state {
                case "revoked": credential.revokedAt = Date(); try await credential.update(on: app.db)
                case "expired": credential.expiresAt = credential.createdAt.addingTimeInterval(1); try await credential.update(on: app.db)
                default: account.disabledAt = Date(); try await account.update(on: app.db)
                }
                configureAuditLog(app, redactor: .init())
                let worker = AsyncPublishJob(database: app.db, store: storage)
                try await app.db.transaction { try await worker.run($0) }
                try await worker.afterRun()
                let current = try await PublishJob.find(id, on: app.db)
                XCTAssertEqual(current?.state, "failed", state); XCTAssertNil(current?.lease); XCTAssertNil(current?.stagingKey)
                let problem = try XCTUnwrap(current?.problemJSON)
                XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 401, state)
                let remaining = await storage.stored(staging), writes = await storage.putCount, opens = await storage.openCount
                XCTAssertNil(remaining); XCTAssertEqual(writes, 0); XCTAssertEqual(opens, 0)
                let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish.rejected").all()
                XCTAssertEqual(events.count, 1); XCTAssertNil(events.first?.$actor.id)
                XCTAssertEqual(events.first?.actorLabel, identity.actorLabel)
            }
        }
    }

    func testQueuedPublicationRejectsMismatchedOrganizationOrActorWithoutImpersonatingAnActor() async throws {
        for field in ["organization", "actor"] {
            try await withDB { app, _ in
                let f = try await self.fixture(app)
                let identity = try await self.publisher(app, f)
                let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
                let owner = try XCTUnwrap(ownerRow).$user.id
                let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
                let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
                if field == "organization" { job.organizationID = f.b } else { job.actorID = owner }
                try await job.update(on: app.db)
                configureAuditLog(app, redactor: .init())
                let worker = AsyncPublishJob(database: app.db, store: storage)
                try await app.db.transaction { try await worker.run($0) }
                try await worker.afterRun()
                let current = try await PublishJob.find(id, on: app.db)
                XCTAssertEqual(current?.state, "failed", field); XCTAssertNil(current?.lease); XCTAssertNil(current?.stagingKey)
                if let problem = current?.problemJSON {
                    XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 403, field)
                } else { XCTFail("Untrusted queued \(field) must have a rejection problem") }
                let remaining = await storage.stored(staging), writes = await storage.putCount
                XCTAssertNil(remaining); XCTAssertEqual(writes, 0)
                let opens = await storage.openCount
                XCTAssertEqual(opens, 0)
                let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish.denied").all()
                XCTAssertEqual(events.count, 1); XCTAssertNil(events.first?.$actor.id)
                XCTAssertEqual(events.first?.actorLabel, "queued-job:" + id.uuidString)
                let releases = try await Release.query(on: app.db).count()
                XCTAssertEqual(releases, 0)
            }
        }
    }


    private enum WorkerAuditFailure: Error { case injected }
    private struct RejectWorkerRejectionAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action == "package.publish.denied" { throw WorkerAuditFailure.injected }
            try await next.create(model, on: db)
        }
    }

    func testQueuedPublicationRetainsItsCleanupOwnerWhenRequiredAuditFails() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let identity = try await self.publisher(app, f)
            let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
            let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
            try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
            app.databases.middleware.use(RejectWorkerRejectionAudit())
            let worker = AsyncPublishJob(database: app.db, store: storage)
            try await app.db.transaction { try await worker.run($0) }
            do { try await worker.afterRun(); XCTFail("Required rejection audit failure must escape") }
            catch WorkerAuditFailure.injected {}
            let current = try await PublishJob.find(id, on: app.db)
            XCTAssertEqual(current?.state, "processing"); XCTAssertEqual(current?.lease, worker.workerID)
            XCTAssertEqual(current?.stagingKey, staging)
            let remaining = await storage.stored(staging), writes = await storage.putCount
            XCTAssertNotNil(remaining); XCTAssertEqual(writes, 0)
            let events = try await AuditEvent.query(on: app.db).count(), releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(events, 0); XCTAssertEqual(releases, 0)
        }
    }

    private actor FailFirstStagingDeletion: ArtifactStore {
        let storage: InMemoryArtifactStore
        var shouldFail = true
        init(_ storage: InMemoryArtifactStore) { self.storage = storage }
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            try await storage.open(storageKey: storageKey, range: range)
        }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
            try await storage.put(storageKey: storageKey, bytes: bytes, contentType: contentType)
        }
        func deleteStaging(storageKey: String) async throws {
            if shouldFail { shouldFail = false; throw ArtifactStoreError.storageUnavailable }
            try await storage.deleteStaging(storageKey: storageKey)
        }
    }

    func testQueuedPublicationRetriesStagingCleanupWithoutPublishingTwice() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let identity = try await self.publisher(app, f), archive = self.publicationArchive()
            let (job, storage) = try await self.queuedPublication(app, identity: identity, bytes: archive)
            let id = try job.requireID(), staging = try XCTUnwrap(job.stagingKey)
            var worker = AsyncPublishJob(database: app.db, store: FailFirstStagingDeletion(storage))
            let claimingWorker = worker
            try await app.db.transaction { try await claimingWorker.run($0) }
            do { try await worker.afterRun(); XCTFail("Cleanup failure must remain observable") }
            catch ArtifactStoreError.storageUnavailable {}
            let currentRow = try await PublishJob.find(id, on: app.db)
            let current = try XCTUnwrap(currentRow)
            XCTAssertEqual(current.state, "succeeded"); XCTAssertEqual(current.stagingKey, staging)
            let remaining = await storage.stored(staging)
            XCTAssertNotNil(remaining)
            let cleanupTime = current.updatedAt.addingTimeInterval(901)
            worker.now = { cleanupTime }
            try await worker.afterRun()
            let gone = await storage.stored(staging), writes = await storage.putCount
            XCTAssertNil(gone); XCTAssertEqual(writes, 1)
            let expired = try await PublishJob.find(id, on: app.db)
            XCTAssertNil(expired, "Expired job can be removed only after staging cleanup")
            let artifacts = try await Artifact.query(on: app.db).all(), releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(artifacts.count, 1); XCTAssertEqual(releases, 1)
            let artifact = try XCTUnwrap(artifacts.first)
            let stored = await storage.stored(artifact.storageKey)
            XCTAssertEqual(stored, archive)
        }
    }


    func testPublicationAndVisibilityChangeUseCompatibleLockOrder() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), gate = PublicationGate()
            let identity = try await self.publisher(app, f), input = try self.publication(identity)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
            try await TeamMembership(organizationID: f.a, teamID: f.teamA, membershipID: f.memberA).create(on: app.db)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA,
                                   subject: .team(f.teamA), permission: .publish).create(on: app.db)
            let holdingTeam = Task {
                try await app.db.transaction { tx in
                    try await PublishJobs.sql(tx).raw("SET LOCAL statement_timeout = '15000ms'").run()
                    try await PublishJobs.sql(tx).raw("SELECT id FROM teams WHERE id = \(bind: f.teamA) FOR UPDATE").run()
                    await gate.markLocked()
                    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                    while !(await gate.released) {
                        guard ContinuousClock.now < deadline else { throw PublicationConcurrencyError.deadline }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            var publishing: Task<SigningPolicyEvaluation, any Error>?
            var visibility: Task<PackageDetailResponse, any Error>?
            do {
                try await self.waitForPublicationGate(gate)
                publishing = Task { try await FluentPublishStore(database: app.db).publish(input) {} }
                let teamWait = try await self.observeOwnerLockWait(sql, containing: "FROM teams t")
                XCTAssertTrue(teamWait, "Publication must hold owner locks before waiting for the team")
                visibility = Task {
                    try await FluentSigningStore(database: app.db).changeVisibility(org: f.a, caller: owner,
                        scope: "access-a", name: "kit", input: .init(visibility: .public, confirmName: "access-a.kit"))
                }
                let ownerWait = try await self.observeOwnerLockWait(sql)
                XCTAssertTrue(ownerWait, "Visibility change must wait for the publication's owner lock")
                await gate.release(); try await holdingTeam.value
                let publication = try XCTUnwrap(publishing), change = try XCTUnwrap(visibility)
                _ = try await publication.value
                let result = try await change.value
                XCTAssertEqual(result.visibility, .public)
            } catch {
                await gate.release(); _ = try? await holdingTeam.value
                if let publishing { _ = try? await publishing.value }
                if let visibility { _ = try? await visibility.value }
                if let code = (error as? PSQLError)?.serverInfo?[.sqlState] { print("VisibilityLockFixtureSQLState:" + code) }
                throw error
            }
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 1)
        }
    }


    func testPackageBootstrapAllowsCurrentOwnerAndAdminWithoutWideningExistingCredentials() async throws {
        for role in [MembershipRole.owner, .admin] {
            try await withDB { app, _ in
                let f = try await self.fixture(app)
                let oldCredential = try await self.publisher(app, f)
                let member = try await Membership.find(f.memberA, on: app.db)
                let current = try XCTUnwrap(member)
                current.role = role; try await current.update(on: app.db)
                app.tokenHasher = MirrorRouteTests.testHasher()
                let actor = AuthenticatedActor(userID: f.user, email: "package-access@example.invalid", name: "Fixture", memberships: [])
                app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
                RegistryRouting.installProblemRenderer(app)
                try routes(app)
                let name = "created-" + role.rawValue, path = "api/orgs/\(f.a)/packages"
                try await app.test(.POST, path, beforeRequest: { request in
                    SigningRouteTests.session(&request)
                    try request.content.encode(["scope": "Access-A", "name": "Created-" + role.rawValue, "visibility": "public"])
                }, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .created, role.rawValue)
                    if response.status == .created {
                        let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
                        XCTAssertEqual(data?["scope"] as? String, "access-a"); XCTAssertEqual(data?["name"] as? String, name)
                        XCTAssertEqual(data?["visibility"] as? String, "public")
                        XCTAssertNotNil((data?["id"] as? String).flatMap(UUID.init(uuidString:)))
                    }
                })
                let package = try await RegistryCore.Package.query(on: app.db).filter(\.$scope.$id == f.scopeA).filter(\.$name == name).first()
                guard let package else { return XCTFail("Explicit package bootstrap must create a package") }
                let packageID = try package.requireID()
                let caps = try await TokenPackageAccess.query(on: app.db).filter(\.$package.$id == packageID).count()
                let grants = try await PackageGrant.query(on: app.db).filter(\.$package.$id == packageID).count()
                let releases = try await Release.query(on: app.db).filter(\.$package.$id == packageID).count()
                XCTAssertEqual(caps, 0); XCTAssertEqual(grants, 0); XCTAssertEqual(releases, 0)
                let authorized = try await PackageAuthorization(database: app.db).allows(
                    .token(tokenID: XCTUnwrap(oldCredential.tokenID), organizationID: f.a), packageID: packageID, required: .packagePublish)
                XCTAssertFalse(authorized, "Creating a package must not widen an existing credential")
                let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.created").all()
                XCTAssertEqual(events.count, 1); XCTAssertEqual(events.first?.$actor.id, f.user)
            }
        }
    }


    private func installPackageManagement(_ app: Application, caller: UUID) throws {
        app.tokenHasher = MirrorRouteTests.testHasher()
        let actor = AuthenticatedActor(userID: caller, email: "package-access@example.invalid", name: "Fixture", memberships: [])
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
        RegistryRouting.installProblemRenderer(app)
        try routes(app)
    }

    func testPackageBootstrapRejectsMembersBeforeBodyAndRequiresSessionCSRF() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            try self.installPackageManagement(app, caller: f.user)
            let path = "api/orgs/\(f.a)/packages"
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json; request.body.writeString("invalid-json")
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            try await app.test(.POST, "api/orgs/\(UUID())/packages", beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json; request.body.writeString("invalid-json")
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            let row = try await Membership.find(f.memberA, on: app.db)
            let member = try XCTUnwrap(row); member.role = .admin; try await member.update(on: app.db)
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.remove(name: DashboardCSRF.header)
                try request.content.encode(["scope": "access-a", "name": "csrf-blocked", "visibility": "public"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.POST, path, beforeRequest: { request in
                try request.content.encode(["scope": "access-a", "name": "session-blocked", "visibility": "public"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request)
                try request.content.encode(["scope": "new-default-private", "name": "kit"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json
                request.body.writeString(#"{"scope":"new-null-private","name":"kit","visibility":null}"#)
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request)
                try request.content.encode(["scope": "access-a", "name": String(repeating: "a", count: 1500), "visibility": "public"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .payloadTooLarge) })
            try await app.test(.POST, path, beforeRequest: { request in
                SigningRouteTests.session(&request)
                try request.content.encode(["scope": "access-a", "name": "bad/name", "visibility": "public"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .unprocessableEntity) })
            let defaultScopes = try await PackageScope.query(on: app.db).filter(\.$name ~~ ["new-default-private", "new-null-private"]).count()
            XCTAssertEqual(defaultScopes, 0)
            let count = try await RegistryCore.Package.query(on: app.db).filter(\.$scope.$id == f.scopeA).count()
            XCTAssertEqual(count, 1)
        }
    }

    private enum PackageBootstrapAuditFailure: Error { case injected }
    private struct RejectPackageBootstrapAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action == "package.created" { throw PackageBootstrapAuditFailure.injected }
            try await next.create(model, on: db)
        }
    }

    func testPackageBootstrapEnforcesNamespaceQuotaDuplicateAndAtomicAudit() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id, store = FluentOrgStore(database: app.db)
            do { _ = try await store.bootstrapPackage(org: f.a, caller: owner, scope: "access-b", name: "foreign", visibility: .public); XCTFail("Foreign namespace must not be adopted") }
            catch OrgStoreError.scopeTaken {}
            do { _ = try await store.bootstrapPackage(org: f.a, caller: owner, scope: "API", name: "reserved", visibility: .public); XCTFail("Reserved namespace must be rejected") }
            catch OrgStoreError.reservedScope {}
            do { _ = try await store.bootstrapPackage(org: f.a, caller: owner, scope: "new-private", name: "limited"); XCTFail("Private package creation must respect plan") }
            catch PublishStoreError.planLimitExceeded {}
            let privateScope = try await PackageScope.query(on: app.db).filter(\.$name == "new-private").first()
            XCTAssertNil(privateScope)
            let created = try await store.bootstrapPackage(org: f.a, caller: owner, scope: "Fresh", name: "First", visibility: .public)
            XCTAssertEqual(created.scope, "fresh"); XCTAssertEqual(created.name, "first")
            do { _ = try await store.bootstrapPackage(org: f.a, caller: owner, scope: "fresh", name: "first", visibility: .public); XCTFail("Duplicate package must conflict") }
            catch PackageBootstrapError.alreadyExists {}
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.created").all()
            XCTAssertEqual(events.count, 1)
            app.databases.middleware.use(RejectPackageBootstrapAudit())
            let failingStore = FluentOrgStore(database: app.db)
            do { _ = try await failingStore.bootstrapPackage(org: f.a, caller: owner, scope: "rollback", name: "kit", visibility: .public); XCTFail("Required audit failure must roll back") }
            catch PackageBootstrapAuditFailure.injected {}
            let rolledBack = try await PackageScope.query(on: app.db).filter(\.$name == "rollback").first()
            XCTAssertNil(rolledBack, "Scope and package must roll back with their audit")
        }
    }


    func testConcurrentPackageBootstrapUsesOnlyTheLastPrivateSlot() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), gate = PublicationGate()
            let limit = try XCTUnwrap(PlanTier.pro.limits.privatePackages)
            let now = Date()
            let subscription = OrganizationSubscription(organizationID: f.b, tier: .pro,
                customerKey: UUID().uuidString, currentPeriodStart: now, currentPeriodEnd: now.addingTimeInterval(3600))
            try await subscription.create(on: app.db)
            for index in 1..<(limit - 1) {
                let package = RegistryCore.Package(scopeID: f.scopeB, name: try PackageName("seed-\(index)"))
                try await package.create(on: app.db)
            }
            let store = FluentOrgStore(database: app.db)
            let blocker = Task {
                try await app.db.transaction { tx in
                    try await PublishJobs.sql(tx).raw("SELECT id FROM organizations WHERE id = \(bind: f.b) FOR UPDATE").run()
                    await gate.markLocked()
                    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                    while !(await gate.released) {
                        guard ContinuousClock.now < deadline else { throw PublicationConcurrencyError.deadline }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            var requests: [Task<PackageBootstrapSummary?, any Error>] = []
            do {
                try await self.waitForPublicationGate(gate)
                requests = ["quota-first", "quota-second"].map { name in
                    Task {
                        do { return try await store.bootstrapPackage(org: f.b, caller: f.user, scope: "access-b", name: name) }
                        catch PublishStoreError.planLimitExceeded { return nil }
                    }
                }
                let bothWaiting = try await self.observeOwnerLockWait(sql, containing: "FROM organizations", minimumCount: 2)
                await gate.release()
                try await blocker.value
                XCTAssertTrue(bothWaiting, "Both requests must be waiting for the same organization lock")
                let first = try await requests[0].value, second = try await requests[1].value
                let winners = [first, second].compactMap { $0 }
                XCTAssertEqual(winners.count, 1)
                let winner = try XCTUnwrap(winners.first)
                let count = try await RegistryCore.Package.query(on: app.db).filter(\.$scope.$id == f.scopeB).count()
                XCTAssertEqual(count, limit)
                let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.created").all()
                XCTAssertEqual(events.map(\.subject), ["access-b.\(winner.name)"])
            } catch {
                await gate.release()
                _ = try? await blocker.value
                for request in requests { _ = try? await request.value }
                throw error
            }
        }
    }


    func testPackageGrantManagementIsIdempotentAndPreservesMemberRoleCeiling() async throws {
        for role in [MembershipRole.owner, .admin] {
            try await withDB { app, _ in
                let f = try await self.fixture(app)
                _ = try await self.publisher(app, f)
                try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
                let caller: UUID
                if role == .owner {
                    let row = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
                    caller = try XCTUnwrap(row).$user.id
                } else {
                    let admin = User(email: "grant-admin@example.invalid", name: "Grant admin")
                    try await admin.create(on: app.db)
                    caller = try admin.requireID()
                    try await Membership(userID: caller, organizationID: f.a, role: .admin).create(on: app.db)
                }
                try self.installPackageManagement(app, caller: caller)
                let base = "api/orgs/\(f.a)/packages/access-a/kit/grants"
                let memberPath = base + "/member/" + f.memberA.uuidString
                func put(_ permission: String) async throws {
                    try await app.test(.PUT, memberPath, beforeRequest: { request in
                        SigningRouteTests.session(&request); try request.content.encode(["permission": permission])
                    }, afterResponse: { response async throws in
                        XCTAssertEqual(response.status, .ok, role.rawValue)
                        if response.status == .ok {
                            let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
                            XCTAssertEqual(data?["permission"] as? String, permission)
                            XCTAssertEqual(data?["subjectType"] as? String, "member")
                            XCTAssertEqual(data?["subjectID"] as? String, f.memberA.uuidString)
                        }
                    })
                }
                try await put("publish"); try await put("publish")
                let allowed = try await PackageAuthorization(database: app.db).allows(
                    .user(userID: f.user, organizationID: f.a), packageID: f.packageA, required: .packagePublish)
                XCTAssertTrue(allowed)
                try await put("read")
                let narrowed = try await PackageAuthorization(database: app.db).allows(
                    .user(userID: f.user, organizationID: f.a), packageID: f.packageA, required: .packagePublish)
                XCTAssertFalse(narrowed)
                try await put("admin")
                let elevated = try await PackageAuthorization(database: app.db).allows(
                    .user(userID: f.user, organizationID: f.a), packageID: f.packageA, required: .packageAdmin)
                XCTAssertFalse(elevated)
                for _ in 0..<2 {
                    try await app.test(.DELETE, memberPath, beforeRequest: SigningRouteTests.session) { response async in
                        XCTAssertEqual(response.status, .noContent)
                    }
                }
                try await app.test(.GET, base, beforeRequest: SigningRouteTests.session) { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    if response.status == .ok {
                        let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [Any]
                        XCTAssertEqual(data?.count, 0)
                    }
                }
                let membership = try await Membership.find(f.memberA, on: app.db)
                XCTAssertEqual(membership?.role, .member)
                let events = try await AuditEvent.query(on: app.db).filter(\.$action ~~ [
                    "package.grant.created", "package.grant.updated", "package.grant.deleted"
                ]).all()
                XCTAssertEqual(events.map(\.action).filter { $0 == "package.grant.created" }.count, 1)
                XCTAssertEqual(events.map(\.action).filter { $0 == "package.grant.updated" }.count, 2)
                XCTAssertEqual(events.map(\.action).filter { $0 == "package.grant.deleted" }.count, 1)
            }
        }
    }


    func testPackageGrantSubjectsAndWritesCannotCrossOrganizationBoundaries() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).delete()
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            let a = try ServiceAccount(organizationID: f.a, name: "Robot"), b = try ServiceAccount(organizationID: f.b, name: "Robot")
            try await a.create(on: app.db); try await b.create(on: app.db)
            a.disabledAt = Date(); try await a.update(on: app.db)
            let accountA = try a.requireID(), accountB = try b.requireID()
            try self.installPackageManagement(app, caller: owner)
            try await app.test(.GET, "api/orgs/\(f.a)/package-grant-subjects", beforeRequest: SigningRouteTests.session) { response async throws in
                XCTAssertEqual(response.status, .ok)
                let rows = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [[String: Any]]
                let ids = Set((rows ?? []).compactMap { $0["subjectID"] as? String })
                XCTAssertTrue(ids.isSuperset(of: [f.memberA.uuidString, f.teamA.uuidString, accountA.uuidString]))
                XCTAssertTrue(ids.isDisjoint(with: [f.memberB.uuidString, f.teamB.uuidString, accountB.uuidString]))
                XCTAssertEqual(rows?.first { $0["subjectID"] as? String == accountA.uuidString }?["disabled"] as? Bool, true)
                XCTAssertFalse((rows ?? []).contains { $0["email"] != nil })
            }
            for (kind, id, expected) in [("team", f.teamA, HTTPResponseStatus.ok), ("service-account", accountA, .ok),
                                          ("member", f.memberB, .notFound), ("team", f.teamB, .notFound), ("service-account", accountB, .notFound)] {
                let path = "api/orgs/\(f.a)/packages/access-a/kit/grants/\(kind)/\(id)"
                try await app.test(.PUT, path, beforeRequest: { request in
                    SigningRouteTests.session(&request); try request.content.encode(["permission": "read"])
                }, afterResponse: { response async in XCTAssertEqual(response.status, expected) })
                if expected == .notFound {
                    try await app.test(.DELETE, path, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
                }
            }
            for path in ["api/orgs/\(f.a)/packages/access-b/kit/grants", "api/orgs/\(f.b)/package-grant-subjects"] {
                try await app.test(.GET, path, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
            }
            let grants = try await PackageGrant.query(on: app.db).filter(\.$package.$id == f.packageA).all()
            XCTAssertEqual(grants.count, 2); XCTAssertTrue(grants.allSatisfy { $0.$organization.id == f.a })
        }
    }

    func testPackageGrantManagementRejectsMemberAdminGrantAndRequiresCSRFAndBoundedJSON() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            let grantRow = try await PackageGrant.query(on: app.db).filter(\.$membership.$id == f.memberA).first()
            let grant = try XCTUnwrap(grantRow); grant.permission = .admin; try await grant.update(on: app.db)
            try self.installPackageManagement(app, caller: f.user)
            let base = "api/orgs/\(f.a)/packages/access-a/kit/grants", path = base + "/member/" + f.memberA.uuidString
            try await app.test(.PUT, path, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json; request.body.writeString("invalid")
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            for item in [base, "api/orgs/\(f.a)/package-grant-subjects"] {
                try await app.test(.GET, item, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
            }
            try await app.test(.DELETE, path, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
            let memberRow = try await Membership.find(f.memberA, on: app.db)
            let member = try XCTUnwrap(memberRow); XCTAssertEqual(member.role, .member)
            member.role = .admin; try await member.update(on: app.db)
            try await app.test(.PUT, path, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.remove(name: DashboardCSRF.header)
                try request.content.encode(["permission": "read"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.PUT, path, beforeRequest: { request in try request.content.encode(["permission": "read"]) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            for (value, expected) in [("org:admin", HTTPResponseStatus.badRequest), (String(repeating: "a", count: 1500), .payloadTooLarge)] {
                try await app.test(.PUT, path, beforeRequest: { request in
                    SigningRouteTests.session(&request); try request.content.encode(["permission": value])
                }, afterResponse: { response async in XCTAssertEqual(response.status, expected) })
            }
            let unchanged = try await PackageGrant.find(grant.requireID(), on: app.db)
            XCTAssertEqual(unchanged?.permission, .admin)
        }
    }

    private enum GrantAuditFailure: Error { case injected }
    private struct RejectPackageGrantAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action.hasPrefix("package.grant.") { throw GrantAuditFailure.injected }
            try await next.create(model, on: db)
        }
    }

    func testPackageGrantAuditFailureRollsBackCreateUpdateAndDelete() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            app.databases.middleware.use(RejectPackageGrantAudit())
            let store = FluentOrgStore(database: app.db)
            do {
                _ = try await store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .team(f.teamA), permission: .publish)
                XCTFail("Create must roll back with required audit")
            } catch GrantAuditFailure.injected {}
            do {
                _ = try await store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .member(f.memberA), permission: .read)
                XCTFail("Update must roll back with required audit")
            } catch GrantAuditFailure.injected {}
            do {
                try await store.removePackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .member(f.memberA))
                XCTFail("Delete must roll back with required audit")
            } catch GrantAuditFailure.injected {}
            let unchanged = try await store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit",
                                                           subject: .member(f.memberA), permission: .publish)
            XCTAssertEqual(unchanged.permission, .publish)
            try await store.removePackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .team(f.teamA))
            let grants = try await PackageGrant.query(on: app.db).filter(\.$package.$id == f.packageA).all()
            XCTAssertEqual(grants.count, 1); XCTAssertEqual(grants.first?.permission, .publish)
            let events = try await AuditEvent.query(on: app.db).filter(\.$action ~~ [
                "package.grant.created", "package.grant.updated", "package.grant.deleted"
            ]).count()
            XCTAssertEqual(events, 0)
        }
    }

    func testConcurrentPackageGrantUpsertsHaveOneRowAndOneCreationAudit() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id, store = FluentOrgStore(database: app.db)
            async let first = store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .team(f.teamA), permission: .publish)
            async let second = store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .team(f.teamA), permission: .publish)
            let results = try await [first, second]
            XCTAssertEqual(results[0].id, results[1].id)
            let grants = try await PackageGrant.query(on: app.db).filter(\.$package.$id == f.packageA).filter(\.$team.$id == f.teamA).count()
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.grant.created").count()
            XCTAssertEqual(grants, 1); XCTAssertEqual(events, 1)
        }
    }


    func testPackageGrantRevocationWaitsForPublicationThenDeniesTheNextRequest() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), gate = PublicationGate(), counter = UploadCounter()
            let identity = try await self.publisher(app, f), input = try self.publication(identity)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            app.databases.middleware.use(PauseAuthorizedRelease(gate: gate))
            let store = FluentOrgStore(database: app.db)
            let publishing = Task { try await FluentPublishStore(database: app.db).publish(input) { await counter.record() } }
            var revoking: Task<Void, any Error>?
            do {
                try await self.waitForPublicationGate(gate)
                revoking = Task {
                    try await store.removePackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit", subject: .member(f.memberA))
                }
                let observed = try await self.observeOwnerLockWait(sql, containing: "FROM packages")
                await gate.release(); _ = try await publishing.value
                try await XCTUnwrap(revoking).value
                XCTAssertTrue(observed, "Grant management must wait for the publication's package SHARE lock")
            } catch {
                await gate.release(); _ = try? await publishing.value
                if let revoking { _ = try? await revoking.value }
                throw error
            }
            do {
                try await FluentPublishStore(database: app.db).publish(self.publication(identity, version: "1.0.1")) { await counter.record() }
                XCTFail("A committed grant revocation must deny the next request")
            } catch let error as PublishStoreError {
                guard case .scopeForbidden = error else { return XCTFail("Expected current grant denial") }
            }
            let uploads = await counter.value(), releases = try await Release.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "package.grant.deleted").count()
            XCTAssertEqual(uploads, 1); XCTAssertEqual(releases, 1); XCTAssertEqual(events, 1)
        }
    }


    private actor IssuedCredentialCapture {
        var value: (String, UUID)?
        func record(token: String, id: UUID) { value = (token, id) }
        func result() -> (String, UUID)? { value }
    }

    func testServiceAccountOwnerCanIssueUseListAndRevokeAPackageCredential() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            _ = try await self.publisher(app, f)
            let ownerRow = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
            let owner = try XCTUnwrap(ownerRow).$user.id
            try self.installPackageManagement(app, caller: owner)
            let base = "api/orgs/\(f.a)/service-accounts"
            try await app.test(.POST, base, beforeRequest: { request in
                SigningRouteTests.session(&request); try request.content.encode(["name": "Release automation"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .created) })
            let accountRow = try await ServiceAccount.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$name == "Release automation").first()
            guard let account = accountRow else { return XCTFail("Service account management endpoint must create an account") }
            let accountID = try account.requireID()
            try await app.test(.PUT, "api/orgs/\(f.a)/packages/access-a/kit/grants/service-account/\(accountID)",
                beforeRequest: { request in
                    SigningRouteTests.session(&request); try request.content.encode(["permission": "publish"])
                }, afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let capture = IssuedCredentialCapture()
            let credentialPath = base + "/" + accountID.uuidString + "/credentials"
            try await app.test(.GET, credentialPath, beforeRequest: SigningRouteTests.session) { response async throws in
                XCTAssertEqual(response.status, .ok)
                XCTAssertTrue(try response.content.decode([ServiceCredentialSummary].self).isEmpty)
            }
            try await app.test(.POST, credentialPath, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json
                request.body.writeString("""
                {"scopes":["package:publish"],"packages":[{"packageID":"\(f.packageA)","permission":"publish"}]}
                """)
            }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .created)
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                if response.status == .created {
                    let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
                    let summary = data?["credential"] as? [String: Any]
                    if let token = data?["token"] as? String, let id = (summary?["id"] as? String).flatMap(UUID.init(uuidString:)) {
                        await capture.record(token: token, id: id)
                    }
                }
            })
            let captured = await capture.result()
            let (token, credentialID) = try XCTUnwrap(captured)
            XCTAssertTrue(token.hasPrefix("swr_sa_"))
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: MirrorRouteTests.testHasher(), envToken: nil)
            let identity = try await authenticator.authenticate(bearer: token, clientIP: nil)
            XCTAssertEqual(identity.serviceAccountID, accountID); XCTAssertEqual(identity.serviceCredentialID, credentialID)
            XCTAssertNil(identity.userID); XCTAssertNil(identity.tokenID)
            let allowed = try await PackageAuthorization(database: app.db).allows(
                .serviceCredential(credentialID: credentialID, organizationID: f.a), packageID: f.packageA, required: .packagePublish)
            XCTAssertTrue(allowed)
            try await app.test(.GET, credentialPath, beforeRequest: SigningRouteTests.session) { response async in
                XCTAssertEqual(response.status, .ok)
                XCTAssertFalse(response.body.string.contains(token)); XCTAssertFalse(response.body.string.contains("tokenHash"))
            }
            let rotationPath = credentialPath + "/" + credentialID.uuidString + "/rotate"
            try await app.test(.POST, rotationPath, beforeRequest: { request in
                SigningRouteTests.session(&request); try request.content.encode(["scopes": ["package:admin"]])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            let rotatedCapture = IssuedCredentialCapture()
            try await app.test(.POST, rotationPath, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.contentType = .json
                request.body.writeString("""
                {"overlapSeconds":300,"scopes":["package:read"],"packages":[{"packageID":"\(f.packageA)","permission":"read"}]}
                """)
            }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .created)
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                if response.status == .created {
                    let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
                    let summary = data?["credential"] as? [String: Any]
                    if let value = data?["token"] as? String, let id = (summary?["id"] as? String).flatMap(UUID.init(uuidString:)) {
                        await rotatedCapture.record(token: value, id: id)
                    }
                }
            })
            let rotated = await rotatedCapture.result()
            let (rotatedToken, rotatedID) = try XCTUnwrap(rotated)
            let nextIdentity = try await authenticator.authenticate(bearer: rotatedToken, clientIP: nil)
            XCTAssertEqual(nextIdentity.serviceCredentialID, rotatedID)
            let nextPublish = try await PackageAuthorization(database: app.db).allows(
                .serviceCredential(credentialID: rotatedID, organizationID: f.a), packageID: f.packageA, required: .packagePublish)
            XCTAssertFalse(nextPublish)
            for _ in 0..<2 {
                try await app.test(.DELETE, credentialPath + "/" + credentialID.uuidString, beforeRequest: SigningRouteTests.session) { response async in
                    XCTAssertEqual(response.status, .noContent)
                }
            }
            do { _ = try await authenticator.authenticate(bearer: token, clientIP: nil); XCTFail("Revoked credential must fail authentication") }
            catch AuthError.invalidToken {}
            _ = try await authenticator.authenticate(bearer: rotatedToken, clientIP: nil)
            try await app.test(.GET, credentialPath, beforeRequest: SigningRouteTests.session) { response async in
                XCTAssertEqual(response.status, .ok)
                XCTAssertFalse(response.body.string.contains(token)); XCTAssertFalse(response.body.string.contains(rotatedToken))
            }
            let summaries = try await FluentOrgStore(database: app.db).serviceCredentials(org: f.a, caller: owner, accountID: accountID)
            let summary = try XCTUnwrap(summaries.first { $0.id == rotatedID })
            let issued = IssuedServiceCredential(credential: summary, token: rotatedToken)
            XCTAssertFalse(String(describing: issued).contains(rotatedToken)); XCTAssertFalse(String(reflecting: issued).contains(rotatedToken))
            let stored = try await sql.raw("SELECT row_to_json(c)::text AS payload FROM service_account_credentials c").all()
            for row in stored {
                let payload = try row.decode(column: "payload", as: String.self)
                XCTAssertFalse(payload.contains(token)); XCTAssertFalse(payload.contains(rotatedToken))
            }
            let audit = try await sql.raw("SELECT row_to_json(a)::text AS payload FROM audit_events a").all()
            for row in audit {
                let payload = try row.decode(column: "payload", as: String.self)
                XCTAssertFalse(payload.contains(token)); XCTAssertFalse(payload.contains(rotatedToken))
            }
            let revocations = try await AuditEvent.query(on: app.db).filter(\.$action == "service-credential.revoked").count()
            XCTAssertEqual(revocations, 1)
        }
    }


    private func managedService(_ app: Application, _ f: Fixture) async throws -> (owner: UUID, account: UUID, credential: UUID, token: String) {
        _ = try await publisher(app, f)
        let row = try await Membership.query(on: app.db).filter(\.$organization.$id == f.a).filter(\.$role == .owner).first()
        let owner = try XCTUnwrap(row).$user.id, store = FluentOrgStore(database: app.db)
        let account = try await store.createServiceAccount(org: f.a, caller: owner, name: "Managed automation")
        _ = try await store.setPackageGrant(org: f.a, caller: owner, scope: "access-a", name: "kit",
                                            subject: .serviceAccount(account.id), permission: .publish)
        let material = MirrorRouteTests.testHasher().generateServiceCredential()
        let credential = try await store.issueServiceCredential(org: f.a, caller: owner, accountID: account.id, tokenHash: material.hash,
            scopes: [.packagePublish], packages: [.init(packageID: f.packageA, permission: .publish)], expiresAt: nil)
        return (owner, account.id, credential.id, material.plaintext)
    }

    func testServiceCredentialIssuanceRequiresBoundedLifetimeCanonicalScopesAndCurrentPackageGrants() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db), hasher = MirrorRouteTests.testHasher()
            let row = try await ServiceAccountCredential.find(setup.credential, on: app.db)
            let credential = try XCTUnwrap(row)
            XCTAssertEqual(credential.expiresAt.timeIntervalSince(credential.createdAt), ServiceCredentialPolicy.defaultLifetime, accuracy: 0.001)
            let invalidScopes: [[TokenScope]] = [[.orgAdmin], [.write], []]
            for scopes in invalidScopes {
                do {
                    _ = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                        tokenHash: hasher.generateServiceCredential().hash, scopes: scopes,
                        packages: [.init(packageID: f.packageA, permission: .publish)], expiresAt: nil)
                    XCTFail("Only nonempty canonical package scopes can be issued")
                } catch ServiceAccountError.invalidScopes {}
            }
            for expiry in [Date().addingTimeInterval(-1), Date().addingTimeInterval(91 * 86400)] {
                do {
                    _ = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                        tokenHash: hasher.generateServiceCredential().hash, scopes: [.packagePublish],
                        packages: [.init(packageID: f.packageA, permission: .publish)], expiresAt: expiry)
                    XCTFail("Past or over-90-day expiry must fail")
                } catch ServiceAccountError.invalidLifetime {}
            }
            let cases: [[ServicePackageCapability]] = [
                [], [.init(packageID: f.packageA, permission: .read), .init(packageID: f.packageA, permission: .read)],
                [.init(packageID: f.packageB, permission: .read)], [.init(packageID: f.packageA, permission: .admin)]
            ]
            for caps in cases {
                do {
                    _ = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                        tokenHash: hasher.generateServiceCredential().hash, scopes: [.packagePublish], packages: caps, expiresAt: nil)
                    XCTFail("Package caps must be unique, same-tenant and within grants/scopes")
                } catch ServiceManagementError.invalidCapabilities {}
            }
            try await store.removePackageGrant(org: f.a, caller: setup.owner, scope: "access-a", name: "kit", subject: .serviceAccount(setup.account))
            do {
                _ = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                    tokenHash: hasher.generateServiceCredential().hash, scopes: [.packagePublish],
                    packages: [.init(packageID: f.packageA, permission: .publish)], expiresAt: nil)
                XCTFail("Current grant is required at issuance")
            } catch ServiceManagementError.invalidCapabilities {}
            let count = try await ServiceAccountCredential.query(on: app.db).filter(\.$serviceAccount.$id == setup.account).count()
            XCTAssertEqual(count, 1)
        }
    }

    func testServiceCredentialRotationCannotExpandScopesCapsOrOverlapAndHasOneSuccessor() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db), hasher = MirrorRouteTests.testHasher()
            do {
                _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                    credentialID: setup.credential, tokenHash: hasher.generateServiceCredential().hash,
                    scopes: [.packageAdmin], packages: nil, expiresAt: nil, overlapSeconds: 300)
                XCTFail("Rotation must not expand scopes")
            } catch ServiceManagementError.scopeExpansion {}
            do {
                _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                    credentialID: setup.credential, tokenHash: hasher.generateServiceCredential().hash, scopes: nil,
                    packages: [.init(packageID: f.packageB, permission: .read)], expiresAt: nil, overlapSeconds: 300)
                XCTFail("Rotation must not add package caps")
            } catch ServiceManagementError.scopeExpansion {}
            for overlap in [-1, 86401] {
                do {
                    _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                        credentialID: setup.credential, tokenHash: hasher.generateServiceCredential().hash,
                        scopes: nil, packages: nil, expiresAt: nil, overlapSeconds: overlap)
                    XCTFail("Overlap must be within 0...24h")
                } catch ServiceManagementError.conflict {}
            }
            let next = hasher.generateServiceCredential()
            let summary = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                credentialID: setup.credential, tokenHash: next.hash, scopes: [.packageRead],
                packages: [.init(packageID: f.packageA, permission: .read)], expiresAt: nil, overlapSeconds: 300)
            let auth = PublishTokenAuthenticator(db: app.db, hasher: hasher, envToken: nil)
            _ = try await auth.authenticate(bearer: setup.token, clientIP: nil)
            _ = try await auth.authenticate(bearer: next.plaintext, clientIP: nil)
            let listed = try await store.serviceCredentials(org: f.a, caller: setup.owner, accountID: setup.account)
            let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(listed)) as? [[String: Any]])
            XCTAssertEqual(metadata.first { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == setup.credential }?["hasSuccessor"] as? Bool,
                           true, "Credential metadata must expose a rotation successor without exposing its secret")
            XCTAssertEqual(metadata.first { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == summary.id }?["hasSuccessor"] as? Bool, false)
            let oldRow = try await ServiceAccountCredential.find(setup.credential, on: app.db)
            let old = try XCTUnwrap(oldRow)
            XCTAssertLessThanOrEqual(old.expiresAt.timeIntervalSinceNow, 300)
            let outsideWindow = try await PackageAuthorization(database: app.db).allows(
                .serviceCredential(credentialID: setup.credential, organizationID: f.a), packageID: f.packageA,
                required: .packageRead, now: old.expiresAt)
            XCTAssertFalse(outsideWindow)
            let publish = try await PackageAuthorization(database: app.db).allows(
                .serviceCredential(credentialID: summary.id, organizationID: f.a), packageID: f.packageA, required: .packagePublish)
            XCTAssertFalse(publish)
            do {
                _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                    credentialID: setup.credential, tokenHash: hasher.generateServiceCredential().hash,
                    scopes: nil, packages: nil, expiresAt: nil, overlapSeconds: 300)
                XCTFail("One parent can have only one rotation successor")
            } catch ServiceManagementError.conflict {}
            let final = hasher.generateServiceCredential()
            _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                credentialID: summary.id, tokenHash: final.hash, scopes: nil, packages: nil, expiresAt: nil, overlapSeconds: 0)
            do { _ = try await auth.authenticate(bearer: next.plaintext, clientIP: nil); XCTFail("Zero overlap must revoke the parent") }
            catch AuthError.invalidToken {}
            _ = try await auth.authenticate(bearer: final.plaintext, clientIP: nil)
        }
    }

    func testServiceReactivationPreservesRevokedCredentialsAndRemovedPackageGrants() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db), material = MirrorRouteTests.testHasher().generateServiceCredential()
            let revoked = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                tokenHash: material.hash, scopes: [.packageRead],
                packages: [.init(packageID: f.packageA, permission: .read)], expiresAt: nil)
            try await store.revokeServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account, credentialID: revoked.id)
            _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account, name: nil, disabled: true)
            let authorization = PackageAuthorization(database: app.db)
            let principal = PackagePrincipal.serviceCredential(credentialID: setup.credential, organizationID: f.a)
            let suspended = try await authorization.allows(principal, packageID: f.packageA, required: .packageRead)
            XCTAssertFalse(suspended)
            try await store.removePackageGrant(org: f.a, caller: setup.owner, scope: "access-a", name: "kit", subject: .serviceAccount(setup.account))
            try self.installPackageManagement(app, caller: setup.owner)
            try await app.test(.PATCH, "api/orgs/\(f.a)/service-accounts/\(setup.account)", beforeRequest: { request in
                SigningRouteTests.session(&request); try request.content.encode(["disabled": false])
            }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                XCTAssertFalse(try response.content.decode(ServiceAccountSummary.self).disabled)
            })
            let removedGrant = try await authorization.allows(principal, packageID: f.packageA, required: .packageRead)
            XCTAssertFalse(removedGrant, "Reactivation must not restore removed package grants")
            _ = try await store.setPackageGrant(org: f.a, caller: setup.owner, scope: "access-a", name: "kit",
                subject: .serviceAccount(setup.account), permission: .publish)
            let restored = try await authorization.allows(principal, packageID: f.packageA, required: .packageRead)
            XCTAssertTrue(restored, "Unexpired and unrevoked credentials can work again within current grants")
            let remainsRevoked = try await authorization.allows(.serviceCredential(credentialID: revoked.id, organizationID: f.a),
                packageID: f.packageA, required: .packageRead)
            XCTAssertFalse(remainsRevoked, "Reactivation must not restore a revoked credential")
        }
    }

    func testServiceAccountActiveNamesAreUniqueAndSuspendedNamesCanBeReused() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db)
            do {
                _ = try await store.createServiceAccount(org: f.a, caller: setup.owner, name: "Managed automation")
                XCTFail("Active service account names must be unique within the organization")
            } catch ServiceManagementError.conflict {}
            _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account, name: nil, disabled: true)
            let replacement = try await store.createServiceAccount(org: f.a, caller: setup.owner, name: "Managed automation")
            XCTAssertNotEqual(replacement.id, setup.account)
            try self.installPackageManagement(app, caller: setup.owner)
            try await app.test(.PATCH, "api/orgs/\(f.a)/service-accounts/\(setup.account)", beforeRequest: { request in
                SigningRouteTests.session(&request); try request.content.encode(["disabled": false])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .conflict) })
            let retained = try await ServiceAccount.find(setup.account, on: app.db)
            XCTAssertNotNil(try XCTUnwrap(retained).disabledAt, "A conflicting reactivation must roll back")
            _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account,
                name: "Recovered automation", disabled: nil)
            let resumed = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account,
                name: nil, disabled: false)
            XCTAssertFalse(resumed.disabled)
            XCTAssertEqual(resumed.name, "Recovered automation")
        }
    }

    func testServiceDisableAndCredentialRevocationCancelOnlyMatchingQueuedJobs() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db), hasher = MirrorRouteTests.testHasher()
            let auth = PublishTokenAuthenticator(db: app.db, hasher: hasher, envToken: nil)
            let firstIdentity = try await auth.authenticate(bearer: setup.token, clientIP: nil)
            let second = hasher.generateServiceCredential()
            let secondSummary = try await store.issueServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                tokenHash: second.hash, scopes: [.packagePublish], packages: [.init(packageID: f.packageA, permission: .publish)], expiresAt: nil)
            let secondIdentity = try await auth.authenticate(bearer: second.plaintext, clientIP: nil)
            let (firstJob, _) = try await self.queuedPublication(app, identity: firstIdentity, bytes: self.publicationArchive(), version: "1.0.0")
            let (secondJob, _) = try await self.queuedPublication(app, identity: secondIdentity, bytes: self.publicationArchive(), version: "1.0.1")
            let normal = try await Token.query(on: app.db).filter(\.$organization.$id == f.a).first()
            let normalID = try XCTUnwrap(normal).requireID()
            let human = PublishIdentity(tokenID: normalID, userID: f.user, organizationID: f.a, actorLabel: "Human", scopes: [.write])
            let (humanJob, _) = try await self.queuedPublication(app, identity: human, bytes: self.publicationArchive(), version: "1.0.2")
            try await store.revokeServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account, credentialID: setup.credential)
            let first = try await PublishJob.find(firstJob.requireID(), on: app.db), pending = try await PublishJob.find(secondJob.requireID(), on: app.db)
            XCTAssertEqual(first?.state, "canceled"); XCTAssertNotNil(first?.stagingKey); XCTAssertEqual(pending?.state, "queued")
            _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account, name: nil, disabled: true)
            let canceled = try await PublishJob.find(secondJob.requireID(), on: app.db), humanPending = try await PublishJob.find(humanJob.requireID(), on: app.db)
            XCTAssertEqual(canceled?.state, "canceled"); XCTAssertNotNil(canceled?.stagingKey); XCTAssertEqual(humanPending?.state, "queued")
            do { _ = try await auth.authenticate(bearer: second.plaintext, clientIP: nil); XCTFail("Disabled service account must reject active keys") }
            catch AuthError.invalidToken {}
            _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account, name: nil, disabled: false)
            _ = try await auth.authenticate(bearer: second.plaintext, clientIP: nil)
            do { _ = try await auth.authenticate(bearer: setup.token, clientIP: nil); XCTFail("Reactivation must not revive a revoked key") }
            catch AuthError.invalidToken {}
            let stored = try await ServiceAccountCredential.find(secondSummary.id, on: app.db)
            XCTAssertNil(stored?.revokedAt)
        }
    }


    func testManagedServiceCredentialsRemainOrganizationOwnedAfterIssuerDeparture() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db)
            _ = try await store.changeRole(org: f.a, caller: setup.owner, targetUserID: f.user, newRole: .owner)
            try await store.removeMember(org: f.a, caller: f.user, targetUserID: setup.owner)
            do { _ = try await store.serviceAccounts(org: f.a, caller: setup.owner); XCTFail("Departed issuer must not retain management access") }
            catch OrgStoreError.notFound {}
            let auth = PublishTokenAuthenticator(db: app.db, hasher: MirrorRouteTests.testHasher(), envToken: nil)
            let identity = try await auth.authenticate(bearer: setup.token, clientIP: nil)
            XCTAssertEqual(identity.organizationID, f.a); XCTAssertNil(identity.userID)
            try await User.query(on: app.db).filter(\.$id == setup.owner).delete()
            _ = try await auth.authenticate(bearer: setup.token, clientIP: nil)
            let account = try await ServiceAccount.find(setup.account, on: app.db), credential = try await ServiceAccountCredential.find(setup.credential, on: app.db)
            XCTAssertEqual(account?.$organization.id, f.a); XCTAssertNil(account?.$creator.id)
            XCTAssertEqual(credential?.$organization.id, f.a); XCTAssertNil(credential?.$issuer.id)
            let listed = try await store.serviceCredentials(org: f.a, caller: f.user, accountID: setup.account)
            XCTAssertEqual(listed.count, 1)
        }
    }

    private enum ServiceAuditFailure: Error { case injected }
    private struct RejectServiceAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action.hasPrefix("service-account.") || model.action.hasPrefix("service-credential.") { throw ServiceAuditFailure.injected }
            try await next.create(model, on: db)
        }
    }

    func testServiceAuditFailureRollsBackCredentialAccountAndQueueMutations() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let hasher = MirrorRouteTests.testHasher(), auth = PublishTokenAuthenticator(db: app.db, hasher: MirrorRouteTests.testHasher(), envToken: nil)
            let identity = try await auth.authenticate(bearer: setup.token, clientIP: nil)
            let (job, _) = try await self.queuedPublication(app, identity: identity, bytes: self.publicationArchive())
            app.databases.middleware.use(RejectServiceAudit())
            let store = FluentOrgStore(database: app.db)
            do { try await store.revokeServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account, credentialID: setup.credential); XCTFail("Revoke must require audit") }
            catch ServiceAuditFailure.injected {}
            do {
                _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                    credentialID: setup.credential, tokenHash: hasher.generateServiceCredential().hash,
                    scopes: nil, packages: nil, expiresAt: nil, overlapSeconds: 0)
                XCTFail("Rotation must require audit")
            } catch ServiceAuditFailure.injected {}
            do { _ = try await store.updateServiceAccount(org: f.a, caller: setup.owner, id: setup.account, name: nil, disabled: true); XCTFail("Disable must require audit") }
            catch ServiceAuditFailure.injected {}
            do { _ = try await store.createServiceAccount(org: f.a, caller: setup.owner, name: "No audit"); XCTFail("Creation must require audit") }
            catch ServiceAuditFailure.injected {}
            let account = try await ServiceAccount.find(setup.account, on: app.db), credential = try await ServiceAccountCredential.find(setup.credential, on: app.db)
            let queued = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertNil(account?.disabledAt); XCTAssertNil(credential?.revokedAt); XCTAssertEqual(queued?.state, "queued")
            let credentials = try await ServiceAccountCredential.query(on: app.db).filter(\.$serviceAccount.$id == setup.account).count()
            let missing = try await ServiceAccount.query(on: app.db).filter(\.$name == "No audit").count()
            XCTAssertEqual(credentials, 1); XCTAssertEqual(missing, 0)
            _ = try await auth.authenticate(bearer: setup.token, clientIP: nil)
        }
    }

    func testServiceManagementIsOwnerOnlyTenantBoundedAndUsesSessionCSRF() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            try self.installPackageManagement(app, caller: f.user)
            let base = "api/orgs/\(f.a)/service-accounts"
            for role in [MembershipRole.member, .admin] {
                let row = try await Membership.find(f.memberA, on: app.db)
                let member = try XCTUnwrap(row); member.role = role; try await member.update(on: app.db)
                try await app.test(.POST, base, beforeRequest: { request in
                    SigningRouteTests.session(&request); request.headers.contentType = .json; request.body.writeString("invalid")
                }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
                try await app.test(.GET, base, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
            }
            let actor = AuthenticatedActor(userID: setup.owner, email: "owner@example.invalid", name: "Owner", memberships: [])
            app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
            let foreign = try ServiceAccount(organizationID: f.b, name: "Foreign")
            try await foreign.create(on: app.db)
            let foreignID = try foreign.requireID()
            for path in [base + "/" + foreignID.uuidString + "/credentials", "api/orgs/\(f.b)/service-accounts"] {
                try await app.test(.GET, path, beforeRequest: SigningRouteTests.session) { response async in XCTAssertEqual(response.status, .notFound) }
            }
            try await app.test(.PATCH, base + "/" + foreignID.uuidString, beforeRequest: { request in
                SigningRouteTests.session(&request); try request.content.encode(["disabled": true])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            try await app.test(.POST, base, beforeRequest: { request in
                SigningRouteTests.session(&request); request.headers.remove(name: DashboardCSRF.header); try request.content.encode(["name": "CSRF blocked"])
            }, afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.POST, base, beforeRequest: { request in try request.content.encode(["name": "Session blocked"]) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            for (name, expected) in [(" ", HTTPResponseStatus.unprocessableEntity), (String(repeating: "a", count: 1500), .payloadTooLarge)] {
                try await app.test(.POST, base, beforeRequest: { request in SigningRouteTests.session(&request); try request.content.encode(["name": name]) },
                    afterResponse: { response async in XCTAssertEqual(response.status, expected) })
            }
        }
    }

    func testConcurrentServiceRotationsCreateOnlyOneSuccessor() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app), setup = try await self.managedService(app, f)
            let store = FluentOrgStore(database: app.db), hasher = MirrorRouteTests.testHasher()
            let attempt: @Sendable (String) async throws -> Bool = { hash in
                do {
                    _ = try await store.rotateServiceCredential(org: f.a, caller: setup.owner, accountID: setup.account,
                        credentialID: setup.credential, tokenHash: hash, scopes: nil, packages: nil, expiresAt: nil, overlapSeconds: 300)
                    return true
                } catch ServiceManagementError.conflict { return false }
            }
            async let first = attempt(hasher.generateServiceCredential().hash)
            async let second = attempt(hasher.generateServiceCredential().hash)
            let results = try await [first, second]
            XCTAssertEqual(results.filter { $0 }.count, 1)
            let count = try await ServiceAccountCredential.query(on: app.db).filter(\.$serviceAccount.$id == setup.account).count()
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "service-credential.rotated").count()
            XCTAssertEqual(count, 2); XCTAssertEqual(events, 1)
        }
    }

    private struct FixturePublisher: PublishAuthenticator {
        let identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard bearer == "publisher-fixture" else { throw AuthError.invalidToken }
            return identity
        }
    }

    func testPublicationJobStatusAndCancellationRequireItsPackageCap() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            let identity = try await self.publisher(app, f)
            try await RegistryCore.Package(scopeID: f.scopeA, name: try PackageName("ungranted-job")).create(on: app.db)
            let input = try QueuedPublishInput(identity: identity, metadata: nil, visibility: .private,
                                               signature: nil, archive: [1, 2, 3], clientIP: nil)
            let id = UUID(), now = Date(), job = PublishJob()
            job.id = id; job.organizationID = f.a; job.actorID = f.user
            job.scope = "access-a"; job.name = "ungranted-job"; job.version = "1.0.0"; job.state = "queued"
            job.inputJSON = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
            job.releaseURL = "https://registry.test/access-a/ungranted-job/1.0.0"
            job.stagingKey = "publish-staging/\(id.uuidString.lowercased()).zip"; job.ready = true; job.attempts = 0
            job.availableAt = now; job.createdAt = now; job.updatedAt = now; job.expiresAt = now.addingTimeInterval(900)
            try await job.create(on: app.db)
            RegistryRouting.installProblemRenderer(app)
            app.publishAuthenticatorFactory = { _ in FixturePublisher(identity: identity) }
            try PublishJobs.boot(routes: RegistryRouting.group(app))
            let headers: HTTPHeaders = ["Authorization": "Bearer publisher-fixture"]
            for method in [HTTPMethod.GET, .DELETE] {
                try await app.test(method, "publish-jobs/" + id.uuidString, headers: headers) { response async in
                    XCTAssertEqual(response.status, .notFound, "Job must not be exposed by organization alone")
                }
            }
            let current = try await PublishJob.find(id, on: app.db)
            XCTAssertEqual(current?.state, "queued", "Unauthorized cancellation must not change the job")
            try await job.delete(on: app.db)
        }
    }

    func testPackageGrantRequiresExactlyOneSameTenantSubjectAndPackage() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,membership_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: f.memberA),'publish')").run()
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,membership_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: f.memberB),'read')").run()
            }
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,team_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageB),\(bind: f.teamA),'read')").run()
            }
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,team_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: f.teamB),'read')").run()
            }
            await self.rejects("23514") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,membership_id,team_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: f.memberA),\(bind: f.teamA),'read')").run()
            }
            await self.rejects("23514") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),'read')").run()
            }
            await self.rejects("23514") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,team_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: f.teamA),'owner')").run()
            }
            let account = UUID()
            try await sql.raw("INSERT INTO service_accounts (id,organization_id,name) VALUES (\(bind: account),\(bind: f.b),'Automation')").run()
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO package_grants (id,organization_id,scope_id,package_id,service_account_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: account),'read')").run()
            }
        }
    }

    func testLegacyTokenResourceCapCannotCrossOrganizationOrPackageScope() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app)
            let token = try Token(organizationID: f.a, name: "Legacy fixture", tokenHash: String(repeating: "a", count: 64), scopes: [.read])
            try await token.create(on: app.db); let id = try token.requireID()
            try await sql.raw("INSERT INTO token_package_access (id,organization_id,scope_id,package_id,token_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeA),\(bind: f.packageA),\(bind: id),'read')").run()
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO token_package_access (id,organization_id,scope_id,package_id,token_id,permission) VALUES (\(bind: UUID()),\(bind: f.b),\(bind: f.scopeB),\(bind: f.packageB),\(bind: id),'read')").run()
            }
            let second = try Token(organizationID: f.a, name: "Separate FK fixture", tokenHash: String(repeating: "b", count: 64), scopes: [.read])
            try await second.create(on: app.db)
            let secondID = try second.requireID()
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO token_package_access (id,organization_id,scope_id,package_id,token_id,permission) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: f.scopeB),\(bind: f.packageA),\(bind: secondID),'read')").run()
            }
        }
    }

    func testServiceAccountSurvivesIssuerDepartureAndUserDeletion() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), id = UUID()
            try await sql.raw("INSERT INTO service_accounts (id,organization_id,name,created_by) VALUES (\(bind: id),\(bind: f.a),'Release automation',\(bind: f.user))").run()
            try await Membership.query(on: app.db).filter(\.$id == f.memberA).delete()
            try await User.query(on: app.db).filter(\.$id == f.user).delete()
            let row = try await sql.raw("SELECT organization_id, created_by FROM service_accounts WHERE id = \(bind: id)").first()
            XCTAssertEqual(try row?.decode(column: "organization_id", as: UUID.self), f.a)
            XCTAssertEqual(try row?.decodeNil(column: "created_by"), true)
        }
    }

    func testServiceCredentialEnforcesHashPackageScopesLifetimeAndTenant() async throws {
        try await withDB { app, sql in
            let f = try await self.fixture(app), account = UUID(), credential = UUID()
            try await sql.raw("INSERT INTO service_accounts (id,organization_id,name) VALUES (\(bind: account),\(bind: f.a),'Release automation')").run()
            let now = Date(timeIntervalSince1970: 1_800_000_000), hash = String(repeating: "b", count: 64)
            try await sql.raw("INSERT INTO service_account_credentials (id,organization_id,service_account_id,token_hash,scopes,created_at,expires_at) VALUES (\(bind: credential),\(bind: f.a),\(bind: account),\(bind: hash),'package:publish',\(bind: now),\(bind: now.addingTimeInterval(30 * 86400)))").run()
            for scopes in ["", "org:admin", "read", "package:read,org:read"] {
                await self.rejects("23514") {
                    try await sql.raw("INSERT INTO service_account_credentials (id,organization_id,service_account_id,token_hash,scopes,created_at,expires_at) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: account),\(bind: String(repeating: "c", count: 64)),\(bind: scopes),\(bind: now),\(bind: now.addingTimeInterval(86400)))").run()
                }
            }
            await self.rejects("23514") {
                try await sql.raw("INSERT INTO service_account_credentials (id,organization_id,service_account_id,token_hash,scopes,created_at,expires_at) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: account),'plaintext-fixture','package:read',\(bind: now),\(bind: now.addingTimeInterval(86400)))").run()
            }
            await self.rejects("23514") {
                try await sql.raw("INSERT INTO service_account_credentials (id,organization_id,service_account_id,token_hash,scopes,created_at,expires_at) VALUES (\(bind: UUID()),\(bind: f.a),\(bind: account),\(bind: String(repeating: "c", count: 64)),'package:read',\(bind: now),\(bind: now.addingTimeInterval(91 * 86400)))").run()
            }
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO service_credential_package_access (id,organization_id,scope_id,package_id,credential_id,permission) VALUES (\(bind: UUID()),\(bind: f.b),\(bind: f.scopeB),\(bind: f.packageB),\(bind: credential),'read')").run()
            }
            await self.rejects("23503") {
                try await sql.raw("INSERT INTO service_account_credentials (id,organization_id,service_account_id,token_hash,scopes,created_at,expires_at) VALUES (\(bind: UUID()),\(bind: f.b),\(bind: account),\(bind: String(repeating: "c", count: 64)),'package:read',\(bind: now),\(bind: now.addingTimeInterval(86400)))").run()
            }
        }
    }

    func testMigrationSnapshotsOnlyExistingPackagesMembersAndTokensWithoutExpandingScopes() async throws {
        try await withDB { app, _ in
            try await CreatePackageAccess().revert(on: app.db)
            let f = try await self.fixture(app)
            let orgKey = try Token(organizationID: f.a, name: "Legacy org", tokenHash: String(repeating: "a", count: 64), scopes: [.write])
            let userKey = try Token(organizationID: f.a, userID: f.user, name: "Legacy user", tokenHash: String(repeating: "b", count: 64), scopes: [.admin])
            let readKey = try Token(organizationID: f.b, name: "Legacy read", tokenHash: String(repeating: "c", count: 64), scopes: [.read])
            let orgOnly = try Token(organizationID: f.a, name: "Organization only", tokenHash: String(repeating: "d", count: 64), scopes: [.orgAdmin])
            do {
                for token in [orgKey, userKey, readKey, orgOnly] { try await token.create(on: app.db) }
                try await CreatePackageAccess().prepare(on: app.db)
                let levels = try await TokenPackageAccess.query(on: app.db).all()
                let orgID = try orgKey.requireID(), userID = try userKey.requireID(), readID = try readKey.requireID()
                XCTAssertEqual(levels.count, 3)
                XCTAssertEqual(levels.first { $0.$token.id == orgID }?.permission, .publish)
                XCTAssertEqual(levels.first { $0.$token.id == userID }?.permission, .publish, "A member's admin-scoped legacy token cannot acquire package admin authority")
                XCTAssertEqual(levels.first { $0.$token.id == readID }?.permission, .read)
                XCTAssertTrue(levels.allSatisfy { $0.$package.id == ($0.$organization.id == f.a ? f.packageA : f.packageB) })
                let initialGrants = try await PackageGrant.query(on: app.db).all()
                XCTAssertEqual(initialGrants.count, 2)
                XCTAssertTrue(initialGrants.allSatisfy { $0.permission == .publish })

                let future = RegistryCore.Package(scopeID: f.scopeA, name: try PackageName("future"))
                try await future.create(on: app.db)
                let newcomer = User(email: "new-member@example.invalid", name: "New member")
                try await newcomer.create(on: app.db)
                let membership = Membership(userID: try newcomer.requireID(), organizationID: f.a, role: .member)
                try await membership.create(on: app.db)
                let newToken = try Token(organizationID: f.a, name: "New token", tokenHash: String(repeating: "e", count: 64), scopes: [.write])
                try await newToken.create(on: app.db)
                let futureGrants = try await PackageGrant.query(on: app.db).filter(\.$package.$id == future.requireID()).count()
                let newcomerGrants = try await PackageGrant.query(on: app.db).filter(\.$membership.$id == membership.requireID()).count()
                let newTokenCaps = try await TokenPackageAccess.query(on: app.db).filter(\.$token.$id == newToken.requireID()).count()
                XCTAssertEqual(futureGrants, 0); XCTAssertEqual(newcomerGrants, 0); XCTAssertEqual(newTokenCaps, 0)
                let stored = try await Token.query(on: app.db).all()
                XCTAssertEqual(stored.first { $0.id == orgID }?.scopesRaw, "write")
                XCTAssertEqual(stored.first { $0.id == userID }?.scopesRaw, "admin")
                XCTAssertEqual(stored.first { $0.id == readID }?.scopesRaw, "read")
            } catch {
                try? await Token.query(on: app.db).filter(\.$organization.$id ~~ [f.a, f.b]).delete(); throw error
            }
            try await Token.query(on: app.db).filter(\.$organization.$id ~~ [f.a, f.b]).delete()
        }
    }

    func testDeletedMembershipTeamAndPackageDoNotReattachGrantsOnRecreation() async throws {
        try await withDB { app, _ in
            let f = try await self.fixture(app)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA, subject: .member(f.memberA), permission: .publish).create(on: app.db)
            try await PackageGrant(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA, subject: .team(f.teamA), permission: .read).create(on: app.db)
            let token = try Token(organizationID: f.a, name: "Organization owned", tokenHash: String(repeating: "f", count: 64), scopes: [.read])
            try await token.create(on: app.db)
            try await TokenPackageAccess(organizationID: f.a, scopeID: f.scopeA, packageID: f.packageA, tokenID: token.requireID(), permission: .read).create(on: app.db)
            try await Membership.query(on: app.db).filter(\.$id == f.memberA).delete()
            let rejoined = Membership(userID: f.user, organizationID: f.a, role: .member)
            try await rejoined.create(on: app.db)
            let grants = try await PackageGrant.query(on: app.db).all()
            XCTAssertEqual(grants.count, 1)
            XCTAssertTrue(grants.allSatisfy { $0.$membership.id == nil })
            let tokenCaps = try await TokenPackageAccess.query(on: app.db).count()
            XCTAssertEqual(tokenCaps, 1, "Human departure does not change organization-token ownership")
            try await Team.query(on: app.db).filter(\.$id == f.teamA).delete()
            try await Team(organizationID: f.a, name: "Platform").create(on: app.db)
            let afterTeam = try await PackageGrant.query(on: app.db).count()
            XCTAssertEqual(afterTeam, 0)
            try await RegistryCore.Package.query(on: app.db).filter(\.$id == f.packageA).delete()
            let recreated = RegistryCore.Package(scopeID: f.scopeA, name: try PackageName("kit"))
            try await recreated.create(on: app.db)
            let afterPackage = try await TokenPackageAccess.query(on: app.db).count()
            XCTAssertEqual(afterPackage, 0)
        }
    }

    func testMigrationRequiresThePublishQueueToBeDrained() async throws {
        try await withDB { app, sql in
            try await CreatePackageAccess().revert(on: app.db)
            let f = try await self.fixture(app), now = Date()
            let job = PublishJob()
            job.organizationID = f.a; job.actorID = nil; job.scope = "access-a"; job.name = "future"; job.version = "1.0.0"
            job.state = "queued"; job.inputJSON = "{}"; job.releaseURL = "https://registry.fixture.invalid/access-a/future/1.0.0"
            job.attempts = 0; job.ready = false; job.availableAt = now; job.createdAt = now; job.updatedAt = now
            job.expiresAt = now.addingTimeInterval(3600)
            try await job.create(on: app.db)
            do {
                try await CreatePackageAccess().prepare(on: app.db)
                XCTFail("An active queue must prevent a partial access snapshot")
            } catch { XCTAssertEqual(error as? PackageAccessMigrationError, .activePublishJobs) }
            let retained = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertEqual(retained?.state, "queued")
            let absent = try await sql.raw("SELECT to_regclass('service_accounts') IS NULL AS absent").first()
            XCTAssertEqual(try absent?.decode(column: "absent", as: Bool.self), true)
            try await job.delete(on: app.db)
            try await CreatePackageAccess().prepare(on: app.db)
        }
    }
}
