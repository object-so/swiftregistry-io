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
        func publish(_ input: PublishInput) async throws -> SigningPolicyEvaluation { if let error { throw error }; return .allow }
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
