import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// (#50) private read 인가 강제를 DB 없이 검증한다(InMemoryPackageQuery + ReadIdentityMiddleware +
/// ReadCachePolicyMiddleware + Bearer 토큰 스텁 인증기). 핵심 불변식:
/// - 익명은 public만 200, private는 **부재와 동일한 404**(anti-enumeration).
/// - 소유 org 토큰(`package:read`)은 그 org의 private를 200, 다른 org 토큰/무효 토큰은 404.
/// - identifiers 역조회도 private는 익명에게 404(식별자 누출 방지).
/// - 자격증명을 제시한 응답은 공유 캐시 금지(`Cache-Control: private, no-store`).
final class ReadAuthorizationRouteTests: XCTestCase {
    private static let registryAccept = "application/vnd.swift.registry.v1+json"
    private static let ownerOrg = UUID()
    private static let otherOrg = UUID()
    private static let reader = UUID()
    private static let ownerToken = UUID()
    private static let otherToken = UUID()
    private static let privateCanonical = (try? RepositoryURL("https://github.com/acme/secret").canonical) ?? "github.com/acme/secret"

    /// org 토큰 → `package:read` 신원으로 매핑하는 스텁(무등록 토큰은 invalidToken → 미들웨어가 익명 처리).
    private struct StubReadAuthenticator: PublishAuthenticator {
        let tokenToOrg: [String: UUID]
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard let org = tokenToOrg[bearer] else { throw AuthError.invalidToken }
            let tokenID = org == ReadAuthorizationRouteTests.ownerOrg ? ReadAuthorizationRouteTests.ownerToken : ReadAuthorizationRouteTests.otherToken
            return PublishIdentity(tokenID: tokenID, userID: ReadAuthorizationRouteTests.reader, organizationID: org, actorLabel: "read-test-token", scopes: [.packageRead])
        }
    }

    /// public 패키지 1개 + private 패키지 1개(ownerOrg 소유)를 담은 인메모리 조회기.
    private static var query: InMemoryPackageQuery {
        let release = InMemoryPackageQuery.ReleaseFixture(
            version: "1.0.0", isYanked: false, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceArchive: nil,
            manifests: [.init(swiftToolsVersion: nil, filename: "Package.swift", content: "// swift-tools-version:5.9")]
        )
        return InMemoryPackageQuery(packages: [
            .init(scope: "demo", name: "public-pkg", canonicalURL: "github.com/demo/public-pkg",
                  releases: [release], visibility: .public),
            .init(scope: "acme", name: "secret", canonicalURL: privateCanonical,
                  releases: [release], visibility: .private, ownerOrganizationID: ownerOrg, ownerOrganizationSlug: "owner-org",
                  authorizedPrincipals: [.token(tokenID: ownerToken, organizationID: ownerOrg)]),
            .init(scope: "acme", name: "ungranted", releases: [release], visibility: .private,
                  ownerOrganizationID: ownerOrg, ownerOrganizationSlug: "owner-org"),
        ])
    }

    private func withReadApp(tokenToOrg: [String: UUID] = [:], audit: CapturingAuditLog = CapturingAuditLog(),
                             _ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in Self.query }
            app.registryBaseURL = "https://registry.test"
            app.auditLogFactory = { _ in audit }
            app.publishAuthenticatorFactory = { _ in StubReadAuthenticator(tokenToOrg: tokenToOrg) }
            let registry = RegistryRouting.group(app)
            let readRoutes = registry.grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
            try readRoutes.register(collection: PackageController())
            try readRoutes.register(collection: ManifestController())
            try readRoutes.register(collection: IdentifiersController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private var acceptHeaders: HTTPHeaders { ["Accept": Self.registryAccept] }
    private func bearerHeaders(_ token: String) -> HTTPHeaders {
        ["Accept": Self.registryAccept, "Authorization": "Bearer \(token)"]
    }

    // MARK: - 익명

    func testAnonymousReadsPublic200() async throws {
        try await withReadApp { app in
            try await app.test(.GET, "demo/public-pkg", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    func testAnonymousReadsPrivate404() async throws {
        // private는 익명에게 부재와 동일한 404(problem+json) — 존재 여부 누출 금지.
        try await withReadApp { app in
            try await app.test(.GET, "acme/secret", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
            // 메타데이터 라우트도 동일하게 404.
            try await app.test(.GET, "acme/secret/1.0.0", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
        }
    }

    func testDomainAbsenceIsTypedButRouterAbsenceIsGeneric() async throws {
        try await withReadApp { app in
            for path in ["acme/secret/1.0.0", "acme/no-such-package/1.0.0"] {
                try await app.test(.GET, path, headers: acceptHeaders) { res async in
                    XCTAssertEqual(res.status, .notFound)
                    XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                    XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                    let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                    XCTAssertEqual(problem?.type, "tag:swiftregistry.io,2026-10-16:registry-resource-not-found")
                    XCTAssertEqual(problem?.status, 404)
                    XCTAssertEqual(problem?.title, "Not Found")
                    XCTAssertEqual(problem?.detail, RegistryReadError.packageNotFound.problem.detail)
                }
            }
            try await app.test(.GET, "unmatched/route/with/too/many/parts", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
                let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem?.type, "about:blank")
            }
        }
    }

    // MARK: - Bearer 토큰(멤버/비멤버)

    func testOwnerOrgTokenReadsPrivate200() async throws {
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.GET, "acme/secret/1.0.0", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    func testSameOrganizationCredentialDoesNotReadAnUngrantedPackage() async throws {
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "acme/ungranted", headers: bearerHeaders("member-tok")) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
        }
    }

    func testOtherOrgTokenReadsPrivate404() async throws {
        // 다른 org 토큰은 이 org의 private를 못 본다(404).
        let audit = CapturingAuditLog()
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg], audit: audit) { app in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
        }
        let records = await audit.all()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.action, "package.read.denied")
        XCTAssertEqual(records.first?.subject, "acme.secret")
        XCTAssertEqual(records.first?.actorLabel, "read-test-token")
        XCTAssertEqual(records.first?.organizationID, Self.ownerOrg)
        XCTAssertEqual(records.first?.organizationLabel, "owner-org")
        XCTAssertEqual(records.first?.actorUserID, Self.reader)
        XCTAssertEqual(records.first?.outcome, .denied)
    }

    func testInvalidTokenTreatedAsAnonymous404() async throws {
        // 무효 토큰(미등록)은 401이 아니라 익명으로 강등 → private 404(public은 여전히 200).
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("bogus")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            try await app.test(.GET, "demo/public-pkg", headers: bearerHeaders("bogus")) { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    // MARK: - identifiers 역조회 누출 방지

    func testIdentifiersHidesPrivateFromAnonymous() async throws {
        let encoded = "https://github.com/acme/secret".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            // 익명: private 매핑은 부재와 동일한 404.
            try await app.test(.GET, "identifiers?url=\(encoded)", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            // 소유 org 토큰: 식별자 노출(200).
            try await app.test(.GET, "identifiers?url=\(encoded)", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    private struct UnboundReadAuthenticator: PublishAuthenticator {
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            PublishIdentity(organizationID: ReadAuthorizationRouteTests.ownerOrg, actorLabel: "unbound-fixture", scopes: [.packageRead])
        }
    }

    func testOrganizationAndScopeWithoutCredentialPrincipalCannotAuthorizePrivateRead() async throws {
        try await withReadApp { app in
            app.publishAuthenticatorFactory = { _ in UnboundReadAuthenticator() }
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("unbound")) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await app.test(.GET, "demo/public-pkg", headers: bearerHeaders("unbound")) { response async in
                XCTAssertEqual(response.status, .ok)
            }
        }
    }

    // MARK: - 캐시 정책(ⓒ)

    func testAuthenticatedResponseIsNotSharedCacheable() async throws {
        // 자격증명을 제시한 응답(public 패키지여도)은 private, no-store로 덮어써 공유 캐시 누출을 막는다.
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "demo/public-pkg", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
            // 익명 public 응답은 컨트롤러의 공유 캐시 헤더를 유지(자격증명 없음).
            try await app.test(.GET, "demo/public-pkg", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.headers.first(name: .cacheControl), "public, no-cache, must-revalidate")
            }
            // 익명 404도 재검증 없이 재사용되면 격리 해제나 새 발행 뒤에 남는다.
            for path in ["acme/secret", "acme/no-such-package/1.0.0"] {
                try await app.test(.GET, path, headers: acceptHeaders) { res async in
                    XCTAssertEqual(res.status, .notFound)
                    XCTAssertEqual(res.headers[.cacheControl], ["public, no-cache, must-revalidate"])
                }
            }
        }
    }

    func testCredentialedErrorResponseIsNotSharedCacheable() async throws {
        // 자격증명을 제시한 **에러 응답**(타 org 토큰 → private 404)도 no-store여야 한다(ProblemErrorMiddleware
        // 경로). 그러지 않으면 인증된 404/410이 공유 캐시에 남는다(Codex 라운드1 #1).
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
        }
    }

    func testAllReadResponsesVaryOnAuthorization() async throws {
        // 익명 응답(성공/에러)도 Vary: Authorization을 가져야 공유 캐시가 자격증명별로 키링한다 — 익명 private 404가
        // 캐시돼 유효 토큰 요청에 재생되는 cross-identity 누출 방지(Codex 라운드1 #2).
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "demo/public-pkg", headers: acceptHeaders) { res async in
                XCTAssertTrue(res.headers[.vary].contains(where: { $0.contains("Authorization") }), "익명 200도 Vary: Authorization")
            }
            try await app.test(.GET, "acme/secret", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertTrue(res.headers[.vary].contains(where: { $0.contains("Authorization") }), "익명 private 404도 Vary: Authorization")
            }
        }
    }

    // MARK: - Basic 인증(SE-0378, password=token)

    func testBasicAuthPasswordAsTokenAuthorizesPrivate() async throws {
        // SwiftPM Basic 모드(`--username/--password`)는 토큰 기반 레지스트리에서 password를 토큰으로 본다.
        var h: HTTPHeaders = ["Accept": Self.registryAccept]
        h.basicAuthorization = .init(username: "token", password: "member-tok")
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app in
            try await app.test(.GET, "acme/secret", headers: h) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
        }
    }
}
