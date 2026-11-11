import Fluent
import FluentPostgresDriver
import SQLKit
import XCTVapor
import NIOCore
@testable import RegistryAPI
import RegistryCore

/// 발행 **실패 감사**(PublishAuditMiddleware)를 **DB 없이** 검증한다(스텁 AuditLogging + 스텁 PublishStore/인증기 +
/// InMemoryArtifactStore). 401/403/409/검증 4xx는 감사 row를 남기고, 성공(201)은 (스토어가 원자적으로 감사하므로)
/// 이 경로에선 남기지 않으며, 어떤 감사에도 토큰 평문이 없음을 확인한다.
final class PublishAuditTests: XCTestCase {
    // PublishRouteTests와 동일한 유효 deflate ZIP 픽스처(검증·추출 통과).
    private static let archiveBase64 = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="
    private static var archiveBytes: [UInt8] { Array(Data(base64Encoded: archiveBase64)!) }
    private static let boundary = "auditboundary"

    actor StubAuditLog: RequiredAuditLogging {
        private(set) var records: [AuditRecord] = []
        func record(_ record: AuditRecord) async { records.append(record) }
        func persist(_ record: AuditRecord) async throws { records.append(record) }
        var all: [AuditRecord] { records }
    }
    struct StubAuth: PublishAuthenticator {
        var identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }
    actor StubPublishStore: PublishStore {
        let reserveError: PublishStoreError?
        let error: PublishStoreError?
        init(reserveError: PublishStoreError? = nil, error: PublishStoreError? = nil) {
            self.reserveError = reserveError; self.error = error
        }
        func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
            if let reserveError { throw reserveError }
        }
        func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation {
            try await storingArchive()
            if let error { throw error }; return .allow }
    }

    static func publisherIdentity() -> PublishIdentity {
        PublishIdentity(tokenID: UUID(), userID: UUID(), organizationID: UUID(),
                        actorLabel: "ci-token", organizationLabel: "acme", scopes: [.packagePublish])
    }

    private enum AuditMode: Equatable, Sendable { case recording, failing, missing, legacy }
    private struct FailingRequiredAudit: RequiredAuditLogging {
        func record(_ record: AuditRecord) async {}
        func persist(_ record: AuditRecord) async throws { throw Abort(.internalServerError) }
    }
    private struct LegacyAudit: AuditLogging {
        func record(_ record: AuditRecord) async {}
    }

    private func withAuditApp(
        identity: PublishIdentity = PublishAuditTests.publisherIdentity(),
        publishStore: any PublishStore = StubPublishStore(),
        auditMode: AuditMode = .recording,
        _ body: (Application, StubAuditLog) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        let auditLog = StubAuditLog()
        do {
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            app.publishAuthenticatorFactory = { _ in StubAuth(identity: identity) }
            app.artifactStoreFactory = { _ in InMemoryArtifactStore() }
            app.publishStoreFactory = { _ in publishStore }
            if auditMode != .missing {
                app.auditLogFactory = { _ in
                    if auditMode == .failing { return FailingRequiredAudit() }
                    if auditMode == .legacy { return LegacyAudit() }
                    return auditLog
                }
            }
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PublishController())
            try await body(app, auditLog)
        } catch {
            try? await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    private func putArchive(_ req: inout XCTHTTPRequest, bearer: String? = "swr_secret-token-value") {
        if let bearer { req.headers.bearerAuthorization = .init(token: bearer) }
        req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
        var buffer = ByteBuffer()
        buffer.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"\r\nContent-Type: application/zip\r\n\r\n")
        buffer.writeBytes(Self.archiveBytes)
        buffer.writeString("\r\n--\(Self.boundary)--\r\n")
        req.body = buffer
    }

    func testBasicPublishAcceptsArbitraryUsernameAndBearerStillWorks() async throws {
        for authorization in ["Basic " + Data("ignored-user:publish-token".utf8).base64EncodedString(), "Bearer publish-token"] {
            try await withAuditApp { app, _ in
                app.publishAuthenticatorFactory = { _ in TokenOnlyAuth(identity: Self.publisherIdentity()) }
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.putArchive(&req, bearer: nil)
                    req.headers.replaceOrAdd(name: "Authorization", value: authorization)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .created)
                })
            }
        }
    }

    private struct TokenOnlyAuth: PublishAuthenticator {
        let identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard bearer == "publish-token" else { throw AuthError.invalidToken }
            return identity
        }
    }

    func testBasicEmptyPasswordAndMalformedBase64Return401WithChallenges() async throws {
        for authorization in ["Basic " + Data("user:".utf8).base64EncodedString(), "Basic !!!"] {
            try await withAuditApp { app, audit in
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.putArchive(&req, bearer: nil)
                    req.headers.replaceOrAdd(name: "Authorization", value: authorization)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unauthorized)
                    XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer, Basic realm=\"swift-registry\"")
                })
                let records = await audit.all
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records.first?.outcome, .denied)
                XCTAssertNil(records.first?.actorUserID)
            }
        }
    }

    func testBasicPublishRejectsRealAccountPasswordAndPreservesTokenAudit() async throws {
        try await withAuditDatabase { app, identity, package, _ in
            let foundUser = try await User.find(identity.userID, on: app.db)
            let user = try XCTUnwrap(foundUser)
            let password = "account-password-fixture"
            let passwords = BcryptPasswordHasher(cost: 4)
            user.passwordHash = try await passwords.hash(password)
            try await user.save(on: app.db)
            let passwordHash = try XCTUnwrap(user.passwordHash)
            let matches = try await passwords.verify(password, against: passwordHash)
            XCTAssertTrue(matches)
            let hasher = try TokenHasher(pepper: "basic-publish-fixture-pepper")
            let secret = "swr_basic-publish-fixture"
            try await Token(organizationID: identity.organizationID, userID: identity.userID, name: "basic-token",
                            tokenHash: hasher.hash(secret), scopes: [.packageRead]).create(on: app.db)
            app.publishAuthenticatorFactory = { PublishTokenAuthenticator(db: $0.db, hasher: hasher, envToken: nil) }
            for (credential, status) in [(user.email + ":" + password, HTTPStatus.unauthorized),
                                          ("arbitrary:" + secret, HTTPStatus.forbidden)] {
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    self.putArchive(&req, bearer: nil)
                    req.headers.replaceOrAdd(name: "Authorization", value: "Basic " + Data(credential.utf8).base64EncodedString())
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, status)
                    XCTAssertFalse(res.body.string.contains(password))
                    XCTAssertFalse(res.body.string.contains(secret))
                    if status == .unauthorized {
                        XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer, Basic realm=\"swift-registry\"")
                    }
                })
            }
            let rows = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(rows.count, 2)
            let attributed = try XCTUnwrap(rows.first { $0.actorLabel == "basic-token" })
            XCTAssertEqual(attributed.$actor.id, identity.userID)
            XCTAssertEqual(attributed.$organization.id, identity.organizationID)
            XCTAssertEqual(attributed.outcome, .denied)
            let publishSecret = "swr_basic-publisher-fixture"
            let publisher = try Token(organizationID: identity.organizationID, userID: identity.userID, name: "basic-publisher",
                                      tokenHash: hasher.hash(publishSecret), scopes: [.packagePublish])
            try await publisher.create(on: app.db)
            try await TokenPackageAccess(organizationID: XCTUnwrap(identity.organizationID), scopeID: package.$scope.id,
                                         packageID: package.requireID(), tokenID: publisher.requireID(), permission: .publish).create(on: app.db)
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.putArchive(&req, bearer: nil)
                req.headers.replaceOrAdd(name: "Authorization", value: "Basic " + Data(("ignored:" + publishSecret).utf8).base64EncodedString())
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
            })
            let successRows = try await AuditEvent.query(on: app.db).all()
            let success = try XCTUnwrap(successRows.first { $0.actorLabel == "basic-publisher" && $0.outcome == .success })
            XCTAssertEqual(success.$actor.id, identity.userID)
            XCTAssertEqual(success.$organization.id, identity.organizationID)
        }
    }

    func testDenialRequiresAuditPersistence() async throws {
        for mode in [AuditMode.failing, .missing, .legacy] {
            for error in [PublishStoreError.scopeForbidden, .duplicateVersion] {
                try await withAuditApp(publishStore: StubPublishStore(reserveError: error), auditMode: mode) { app, _ in
                    for authenticated in [false, true] {
                        try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                            self.putArchive(&req, bearer: authenticated ? "required-audit-fixture-token" : nil)
                        }, afterResponse: { res async in
                            XCTAssertEqual(res.status, .internalServerError)
                            XCTAssertFalse(res.body.string.contains("required-audit-fixture-token"))
                        })
                    }
                }
            }
        }
    }

    func testAuthenticatedDenialCannotDropRequiredAttribution() async throws {
        let valid = Self.publisherIdentity()
        for (actor, org) in [(String?.none, valid.organizationLabel), (valid.actorLabel, String?.none), (" ", valid.organizationLabel)] {
            let identity = PublishIdentity(tokenID: valid.tokenID, userID: valid.userID, organizationID: valid.organizationID,
                                           actorLabel: actor, organizationLabel: org, scopes: valid.scopes)
            try await withAuditApp(identity: identity, publishStore: StubPublishStore(reserveError: .scopeForbidden)) { app, audit in
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                })
                let records = await audit.all
                XCTAssertTrue(records.isEmpty)
            }
        }
    }

    func testServiceTokenDenialCannotLoseActorLabel() async throws {
        let valid = Self.publisherIdentity()
        let identity = PublishIdentity(tokenID: valid.tokenID, organizationID: valid.organizationID,
                                       organizationLabel: valid.organizationLabel, scopes: valid.scopes)
        try await withAuditApp(identity: identity, publishStore: StubPublishStore(reserveError: .scopeForbidden)) { app, audit in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                XCTAssertEqual(res.status, .internalServerError)
            })
            let records = await audit.all
            XCTAssertTrue(records.isEmpty)
        }
    }

    private func withAuditDatabase(_ body: (Application, PublishIdentity, RegistryCore.Package, InMemoryArtifactStore) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Disposable PostgreSQL integration is not configured")
        }
        let identity = Self.publisherIdentity()
        try await withAuditApp(identity: identity) { app, _ in
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            let org = try XCTUnwrap(identity.organizationID), user = try XCTUnwrap(identity.userID)
            do {
                try await Organization(id: org, name: "Acme", slug: "acme").create(on: app.db)
                try await OrganizationSubscription(organizationID: org, tier: .pro, customerKey: UUID().uuidString,
                    currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
                try await User(id: user, email: "publisher@example.com", name: "Publisher").create(on: app.db)
                try await Membership(userID: user, organizationID: org, role: .owner).create(on: app.db)
                let scope = PackageScope(organizationID: org, scope: try Scope("acme"))
                try await scope.create(on: app.db)
                let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"))
                try await package.create(on: app.db)
                let token = try Token(id: identity.tokenID, organizationID: org, userID: user, name: "ci-token",
                                      tokenHash: TokenHasher(pepper: "audit-fixture").generate().hash, scopes: identity.scopes)
                try await token.create(on: app.db)
                try await TokenPackageAccess(organizationID: org, scopeID: scope.requireID(), packageID: package.requireID(),
                                             tokenID: token.requireID(), permission: .publish).create(on: app.db)
                let artifacts = InMemoryArtifactStore()
                app.artifactStoreFactory = { _ in artifacts }
                configurePublishStore(app)
                configureAuditLog(app, redactor: .init())
                try await body(app, identity, package, artifacts)
            } catch {
                try? await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
                try? await app.autoRevert()
                throw error
            }
            // Remove owned granular-scope tokens before the legacy CHECK is restored.
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
            try await app.autoRevert()
        }
    }

    private struct LateRejectingStore: PublishStore {
        let base: FluentPublishStore
        func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
            try await base.reserve(coordinates, identity: identity)
        }
        func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial {
            try await base.signingMaterial(coordinates, identity: identity)
        }
        func checkSigningPolicy(_ coordinates: PublishCoordinates, identity: PublishIdentity, signer: SigningCertificate?) async throws -> SigningPolicyEvaluation {
            try await base.checkSigningPolicy(coordinates, identity: identity, signer: signer)
        }
        func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation {
            guard let org = input.identity.organizationID, let user = input.identity.userID else { throw Abort(.internalServerError) }
            return try await base.publish(input, storingArchive: {
                try await storingArchive()
                // Change policy after preflight and upload, before the final transaction recheck.
                _ = try await FluentSigningStore(database: base.database).updateSigningPolicy(
                    org: org, caller: user, scope: input.coordinates.scope.value, name: input.coordinates.name.value,
                    input: .init(requireSignature: true, enforcement: "reject", allowedSigners: []))
            })
        }
    }

    func testProductionTokenDenialPersistsAttribution() async throws {
        for serviceToken in [false, true] {
            try await withAuditDatabase { app, identity, _, _ in
                let secret = "swr_database-publish-audit-fixture"
                let hasher = try TokenHasher(pepper: "publish-audit-fixture-pepper")
                let user = serviceToken ? nil : identity.userID
                try await Token(organizationID: identity.organizationID, userID: user, name: "ci-token",
                                tokenHash: hasher.hash(secret), scopes: [.packageRead]).create(on: app.db)
                app.publishAuthenticatorFactory = { PublishTokenAuthenticator(db: $0.db, hasher: hasher, envToken: nil) }
                let start = Date()
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0, bearer: secret) }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .forbidden)
                    XCTAssertFalse(res.body.string.contains(secret))
                })
                let rows = try await AuditEvent.query(on: app.db).all()
                XCTAssertEqual(rows.count, 1)
                let row = try XCTUnwrap(rows.first)
                XCTAssertEqual(row.action, "package.publish.denied")
                XCTAssertEqual(row.outcome, .denied)
                XCTAssertEqual(row.$organization.id, identity.organizationID)
                XCTAssertEqual(row.organizationLabel, "acme")
                XCTAssertEqual(row.$actor.id, user)
                XCTAssertEqual(row.actorLabel, "ci-token")
                XCTAssertEqual(row.subject, "acme/tool@1.0.0")
                XCTAssertEqual(row.detail, "http=403")
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.createdAt), start)
                XCTAssertLessThanOrEqual(try XCTUnwrap(row.createdAt), Date())
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                for payload in try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all() {
                    XCTAssertFalse(try payload.decode(column: "payload", as: String.self).contains(secret))
                }
            }
        }
    }

    func testAnonymousDuplicateAndValidationAuditsPersistInDatabase() async throws {
        try await withAuditDatabase { app, identity, package, artifacts in
            try await app.test(.PUT, "acme/tool/1.0.0", afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            try await Release(packageID: package.requireID(), version: SemanticVersion("1.0.0")).create(on: app.db)
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                XCTAssertEqual(res.status, .conflict)
            })
            try await app.test(.PUT, "acme/tool/2.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "swr_database-validation-fixture")
                req.headers.contentType = .plainText
                req.body = ByteBuffer(string: "not-multipart")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
            let rows = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(rows.count, 3)
            let anonymous = try XCTUnwrap(rows.first { $0.detail == "http=401" })
            XCTAssertEqual(anonymous.actorLabel, "anonymous")
            XCTAssertNil(anonymous.$actor.id)
            XCTAssertNil(anonymous.$organization.id)
            for status in ["http=409", "http=415"] {
                let row = try XCTUnwrap(rows.first { $0.detail == status })
                XCTAssertEqual(row.action, "package.publish.rejected")
                XCTAssertEqual(row.outcome, .failure)
                XCTAssertEqual(row.$actor.id, identity.userID)
                XCTAssertEqual(row.$organization.id, identity.organizationID)
            }
            let puts = await artifacts.putCount
            XCTAssertEqual(puts, 0)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            for payload in try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all() {
                let value = try payload.decode(column: "payload", as: String.self)
                XCTAssertFalse(value.contains("swr_secret-token-value"))
                XCTAssertFalse(value.contains("swr_database-validation-fixture"))
            }
        }
    }

    func testFinalPolicyRejectionPersistsOutsideRolledBackPublish() async throws {
        try await withAuditDatabase { app, identity, _, artifacts in
            app.publishStoreFactory = { LateRejectingStore(base: FluentPublishStore(database: $0.db)) }
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                XCTAssertEqual(res.status, .forbidden)
            })
            let rows = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(rows.count, 3)
            for action in ["package.publish.denied", "publish.signing_policy.rejected"] {
                let row = try XCTUnwrap(rows.first { $0.action == action })
                XCTAssertEqual(row.outcome, .denied)
                XCTAssertEqual(row.$organization.id, identity.organizationID)
                XCTAssertEqual(row.$actor.id, identity.userID)
                XCTAssertEqual(row.actorLabel, "ci-token")
            }
            XCTAssertEqual(rows.first { $0.action == "publish.signing_policy.rejected" }?.detail, "reason=unsigned")
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            XCTAssertFalse(rows.contains { $0.action == "package.publish" })
            let puts = await artifacts.putCount
            XCTAssertEqual(puts, 1)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            for payload in try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all() {
                XCTAssertFalse(try payload.decode(column: "payload", as: String.self).contains("swr_secret-token-value"))
            }
        }
    }

    func testDatabaseAuditFailureBlocksDenialResponse() async throws {
        let cases: [(String, SQLQueryString)] = [
            ("general", "ALTER TABLE audit_events ADD CONSTRAINT reject_required_audit_fixture CHECK (action <> 'package.publish.denied')"),
            ("policy", "ALTER TABLE audit_events ADD CONSTRAINT reject_required_audit_fixture CHECK (action <> 'publish.signing_policy.rejected')"),
        ]
        for (kind, constraint) in cases {
            try await withAuditDatabase { app, _, package, _ in
                let policy = try SigningPolicyInput(requireSignature: true, enforcement: "reject", allowedSigners: []).policy()
                try await PackageSigningPolicyRecord(packageID: package.requireID(), policy: policy).create(on: app.db)
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                try await sql.raw(constraint).run()
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertFalse(res.body.string.contains("reject_required_audit_fixture"))
                })
                let partial = try await AuditEvent.query(on: app.db).all()
                XCTAssertEqual(partial.count, kind == "policy" ? 1 : 0)
                XCTAssertTrue(partial.allSatisfy { $0.action == "package.publish.denied" })
                try await sql.raw("ALTER TABLE audit_events DROP CONSTRAINT reject_required_audit_fixture").run()
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .forbidden)
                })
                let count = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(count, partial.count + 2)
            }
        }
    }

    // MARK: - 실패 감사

    func testAuthFailureRecordsDeniedAuditAsAnonymous() async throws {
        try await withAuditApp { app, auditLog in
            // bearer 없음 → AuthGuard 401(인증기 호출 전).
            try await app.test(.PUT, "acme/tool/1.0.0", afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
            let records = await auditLog.all
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.action, "package.publish.denied")
            XCTAssertEqual(records.first?.outcome, .denied)
            XCTAssertEqual(records.first?.actorLabel, "anonymous")
            XCTAssertEqual(records.first?.subject, "acme/tool@1.0.0")
        }
    }

    func testForbiddenRecordsDeniedAudit() async throws {
        try await withAuditApp(publishStore: StubPublishStore(reserveError: .scopeForbidden)) { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.putArchive(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let records = await auditLog.all
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.action, "package.publish.denied")
            XCTAssertEqual(records.first?.outcome, .denied)
            XCTAssertEqual(records.first?.actorLabel, "ci-token")
            XCTAssertEqual(records.first?.organizationLabel, "acme")
        }
    }

    func testScopeDeniedRecordsActorNotAnonymous() async throws {
        // read-only 토큰(package:read)은 package:publish 권한이 없어 **AuthGuard 자체가** 403을 던진다.
        // 신원은 인증됐고 scope만 부족하므로, 실패 감사는 anonymous가 아니라 실제 actor/org에 귀속해야 한다
        // (AuthGuard가 scope 검사 전에 publishIdentity를 저장 — 미저장 시 anonymous로 기록되는 회귀 방지).
        let readOnly = PublishIdentity(tokenID: UUID(), userID: UUID(), organizationID: UUID(),
                                       actorLabel: "ci-readonly", organizationLabel: "acme", scopes: [.packageRead])
        try await withAuditApp(identity: readOnly) { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.putArchive(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let records = await auditLog.all
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.action, "package.publish.denied")
            XCTAssertEqual(records.first?.outcome, .denied)
            XCTAssertEqual(records.first?.actorLabel, "ci-readonly", "scope 거부도 실제 actor에 귀속(anonymous 아님)")
            XCTAssertEqual(records.first?.organizationLabel, "acme")
        }
    }

    func testPlanLimitReturns403ProblemAndDeniedAudit() async throws {
        try await withAuditApp(publishStore: StubPublishStore(error: .planLimitExceeded)) { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { self.putArchive(&$0) }) { res async in
                XCTAssertEqual(res.status, .forbidden)
                let problem = try? JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                XCTAssertEqual(problem?["detail"] as? String, "요금제 한도")
            }
            let records = await auditLog.all
            XCTAssertEqual(records.first?.action, "package.publish.denied")
            XCTAssertEqual(records.first?.outcome, .denied)
        }
    }

    func testDuplicateRecordsRejectedAudit() async throws {
        try await withAuditApp(publishStore: StubPublishStore(error: .duplicateVersion)) { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.putArchive(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let records = await auditLog.all
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.action, "package.publish.rejected")
            XCTAssertEqual(records.first?.outcome, .failure)
            XCTAssertEqual(records.first?.detail, "http=409")
        }
    }

    func testValidationFailureRecordsRejectedAudit() async throws {
        try await withAuditApp { app, auditLog in
            // 비-multipart 본문 → 415(4xx).
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "swr_secret-token-value")
                req.headers.contentType = .plainText
                req.body = ByteBuffer(string: "not-multipart")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
            let records = await auditLog.all
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.action, "package.publish.rejected")
            XCTAssertEqual(records.first?.outcome, .failure)
        }
    }

    func testSuccessRecordsNoFailureAudit() async throws {
        // 성공(201)은 스토어가 트랜잭션에서 감사 — 이 미들웨어 경로는 실패만 기록하므로 0건.
        try await withAuditApp { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.putArchive(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            let records = await auditLog.all
            XCTAssertTrue(records.isEmpty, "성공은 실패 감사를 남기지 않는다")
        }
    }

    func testAuditNeverContainsTokenPlaintext() async throws {
        try await withAuditApp(publishStore: StubPublishStore(reserveError: .scopeForbidden)) { app, auditLog in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.putArchive(&req, bearer: "swr_super-secret-12345")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let records = await auditLog.all
            for record in records {
                XCTAssertFalse(record.subject.contains("swr_super-secret"), "subject에 토큰 없음")
                XCTAssertFalse((record.detail ?? "").contains("swr_super-secret"), "detail에 토큰 없음")
                XCTAssertFalse((record.actorLabel ?? "").contains("swr_super-secret"), "actorLabel에 토큰 없음")
            }
        }
    }
}
