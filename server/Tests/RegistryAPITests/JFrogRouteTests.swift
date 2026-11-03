import Fluent
import FluentPostgresDriver
import SQLKit
import XCTVapor
import Logging
@testable import RegistryAPI
import RegistryCore

final class JFrogRouteTests: XCTestCase {
    static let org = UUID()
    static let integrationID = UUID()
    static let input = JFrogInput(name: "acme", baseURL: "https://acme.jfrog.io/swift", repositoryKey: "swift-virtual",
                                  storeType: .virtual, authReference: .init(kind: "environmentVariable", identifier: "JFROG_TOKEN"))
    static var root: String { "api/orgs/\(org)/integrations/jfrog" }
    static var item: String { "\(root)/\(integrationID)" }

    actor Store: JFrogManaging {
        let error: JFrogStoreError?
        private(set) var ownerChecks: [Bool] = []
        init(error: JFrogStoreError? = nil) { self.error = error }
        func summary(org: UUID, id: UUID = integrationID, input: JFrogInput = input) throws -> JFrogSummary {
            if let error { throw error }
            let model = try input.model(org: org); model.id = id
            return try JFrogSummary(model)
        }
        func create(org: UUID, caller: UUID, input: JFrogInput) async throws -> JFrogSummary {
            XCTAssertEqual(caller, MirrorRouteTests.actorUserID)
            return try summary(org: org, input: input)
        }
        func list(org: UUID, caller: UUID) async throws -> [JFrogSummary] { [try summary(org: org)] }
        func get(org: UUID, caller: UUID, id: UUID, ownerOnly: Bool) async throws -> JFrogSummary {
            guard org == JFrogRouteTests.org, id == integrationID else { throw JFrogStoreError.notFound }
            ownerChecks.append(ownerOnly)
            return try summary(org: org, id: id)
        }
        func update(org: UUID, caller: UUID, id: UUID, input: JFrogPatch) async throws -> JFrogSummary {
            let model = try JFrogRouteTests.input.model(org: org)
            return try summary(org: org, id: id, input: input.merging(model))
        }
        func delete(org: UUID, caller: UUID, id: UUID) async throws { if let error { throw error } }
        func checks() -> [Bool] { ownerChecks }
    }

    actor Probe: JFrogConnectionProbing {
        let result: JFrogProbeResult
        private(set) var token: String?
        init(_ status: JFrogProbeResult.Status) { result = .init(status: status, authenticated: status == .ok ? true : nil) }
        func probe(baseURL: String, token: String?) async -> JFrogProbeResult {
            self.token = token
            return .init(status: result.status, authenticated: token == nil ? nil : result.authenticated)
        }
        func receivedToken() -> String? { token }
    }

    final class Logs: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func append(_ value: String) { lock.lock(); defer { lock.unlock() }; entries.append(value) }
        func text() -> String { lock.lock(); defer { lock.unlock() }; return entries.joined(separator: "\n") }
    }
    struct Capture: LogHandler {
        let logs: Logs
        var metadata: Logger.Metadata = [:]
        var logLevel: Logger.Level = .trace
        subscript(metadataKey key: String) -> Logger.Metadata.Value? {
            get { metadata[key] }
            set { metadata[key] = newValue }
        }
        func log(level: Logger.Level, message: Logger.Message, metadata: Logger.Metadata?, source: String, file: String, function: String, line: UInt) {
            logs.append("\(message) \(self.metadata) \(metadata ?? [:])")
        }
    }

    private enum AuditMode { case capture, failing, missing }
    private struct FailingRequiredAuditLog: RequiredAuditLogging {
        func record(_ record: AuditRecord) async {}
        func persist(_ record: AuditRecord) async throws { throw Abort(.internalServerError) }
    }

    private func withApp(store: Store = Store(), probe: any JFrogConnectionProbing = Probe(.ok), authenticated: Bool = true, auditMode: AuditMode = .capture, hasOrgLabel: Bool = true,
                         _ body: (Application, CapturingAuditLog, Logs) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let audit = CapturingAuditLog(); let logs = Logs()
        app.logger = Logger(label: "jfrog-test") { _ in Capture(logs: logs) }
        app.logger.info("JFrog log capture active")
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = MirrorRouteTests.testHasher()
        let actor = AuthenticatedActor(userID: MirrorRouteTests.actorUserID, email: "me@example.com", name: "Me",
                                       memberships: hasOrgLabel ? [.init(organizationID: Self.org, slug: "jfrog-org", name: "JFrog", role: .owner)] : [])
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: authenticated ? actor : nil) }
        app.jfrogStoreFactory = { _ in store }; app.jfrogProbe = probe
        if auditMode != .missing {
            app.auditLogFactory = { _ in
                if auditMode == .failing { return FailingRequiredAuditLog() }
                return audit
            }
        }
        do {
            try app.register(collection: JFrogController())
            try await body(app, audit, logs)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    private static func session(_ req: inout XCTHTTPRequest) {
        req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
        req.addCSRF(hasher: MirrorRouteTests.testHasher())
        req.headers.contentType = .json
    }

    func testNoOutboundAPIProbeNeverResolvesOrRequests() async throws {
        let probe = JFrogConnectionProbe(resolve: { _, _ in
            XCTFail("no-outbound must precede DNS")
            return ["8.8.8.8"]
        }, request: { _, _, _, _, _ in
            XCTFail("no-outbound must precede HTTP and proxy CONNECT")
            return 200
        }, noOutbound: OutboundPolicy.noOutbound("true"))
        try await withApp(probe: probe) { app, _, _ in
            try await app.test(.POST, Self.item + "/test-connection", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(JFrogProbeRequest(token: nil))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode(JFrogProbeResult.self).status, .blocked)
            })
        }
    }

    func testProbeAndSyncRequireTenantBoundAuditPersistence() async throws {
        for (mode, label) in [(AuditMode.failing, true), (.missing, true), (.capture, false)] {
            try await withApp(auditMode: mode, hasOrgLabel: label) { app, _, _ in
                for suffix in ["/test-connection", "/sync"] {
                    try await app.test(.POST, Self.item + suffix, beforeRequest: { req in
                        Self.session(&req)
                        if suffix == "/test-connection" { try req.content.encode(JFrogProbeRequest(token: "audit-failure-fixture-token")) }
                    }, afterResponse: { res async in
                        XCTAssertEqual(res.status, .internalServerError)
                        XCTAssertFalse(res.body.string.contains("audit-failure-fixture-token"))
                    })
                }
            }
        }
    }

    private func withDatabaseApp(_ body: (Application, Logs) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Disposable PostgreSQL integration is not configured")
        }
        try await withApp { app, _, logs in
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            do {
                try await Organization(id: Self.org, name: "JFrog", slug: "jfrog-org").create(on: app.db)
                try await User(id: MirrorRouteTests.actorUserID, email: "me@example.com", name: "Me").create(on: app.db)
                try await Membership(userID: MirrorRouteTests.actorUserID, organizationID: Self.org, role: .owner).create(on: app.db)
                let integration = try Self.input.model(org: Self.org)
                integration.id = Self.integrationID
                try await integration.create(on: app.db)
                app.jfrogStoreFactory = { FluentJFrogStore(database: $0.db) }
                configureAuditLog(app, redactor: .init())
                try await body(app, logs)
            } catch {
                try? await app.autoRevert()
                throw error
            }
            try await app.autoRevert()
        }
    }

    func testProbeAndSyncPersistTenantBoundAuditsInDatabase() async throws {
        try await withDatabaseApp { app, logs in
            let secret = "database-one-shot-jfrog-fixture-token"
            let start = Date()
            for status in [JFrogProbeResult.Status.ok, .unauthorized, .forbidden, .blocked, .unreachable, .unexpected] {
                app.jfrogProbe = Probe(status)
                try await app.test(.POST, Self.item + "/test-connection", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(JFrogProbeRequest(token: secret))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertFalse(res.body.string.contains(secret))
                })
            }
            try await app.test(.POST, Self.item + "/sync", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertEqual(try res.content.decode(JFrogSyncResponse.self).state, .stubComplete)
            })
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 7)
            XCTAssertEqual(events.filter { $0.action == "jfrog.connection-tested" }.count, 6)
            XCTAssertEqual(events.filter { $0.action == "jfrog.sync-requested" && $0.outcome == .requested }.count, 1)
            for (outcome, count) in [(AuditOutcome.success, 1), (.denied, 3), (.failure, 2), (.requested, 1)] {
                XCTAssertEqual(events.filter { $0.outcome == outcome }.count, count)
            }
            for event in events {
                XCTAssertEqual(event.$organization.id, Self.org)
                XCTAssertEqual(event.organizationLabel, "jfrog-org")
                XCTAssertEqual(event.$actor.id, MirrorRouteTests.actorUserID)
                XCTAssertEqual(event.actorLabel, "me@example.com")
                XCTAssertEqual(event.subject, Self.integrationID.uuidString)
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(event.createdAt), start)
                XCTAssertLessThanOrEqual(try XCTUnwrap(event.createdAt), Date())
            }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            for row in try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all() {
                XCTAssertFalse(try row.decode(column: "payload", as: String.self).contains(secret))
            }
            XCTAssertFalse(logs.text().contains(secret))
        }
    }

    func testDatabaseAuditInsertFailureDoesNotCompleteProbeOrSync() async throws {
        try await withDatabaseApp { app, _ in
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE audit_events ADD CONSTRAINT reject_jfrog_request_fixture CHECK (action NOT IN ('jfrog.connection-tested', 'jfrog.sync-requested'))").run()
            for suffix in ["/test-connection", "/sync"] {
                try await app.test(.POST, Self.item + suffix, beforeRequest: { req in
                    Self.session(&req)
                    if suffix == "/test-connection" { try req.content.encode(JFrogProbeRequest(token: "database-failure-fixture-token")) }
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertFalse(res.body.string.contains("reject_jfrog_request_fixture"))
                    XCTAssertFalse(res.body.string.contains("database-failure-fixture-token"))
                })
            }
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testCRUDShapesDoNotDuplicateStoreAudit() async throws {
        let store = Store()
        try await withApp(store: store) { app, audit, _ in
            try await app.test(.POST, Self.root, beforeRequest: { req in
                Self.session(&req); try req.content.encode(Self.input)
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .created)
                let response = try res.content.decode(JFrogResponse.self)
                XCTAssertEqual(response.organizationID, Self.org)
                XCTAssertEqual(response.authReference, Self.input.authReference)
                XCTAssertFalse(res.body.string.contains("\"token\""))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
            try await app.test(.GET, Self.root, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok); XCTAssertEqual(try res.content.decode([JFrogResponse].self).count, 1)
            })
            try await app.test(.GET, Self.item, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok); XCTAssertEqual(try res.content.decode(JFrogResponse.self).id, Self.integrationID)
            })
            try await app.test(.PATCH, Self.item, beforeRequest: { req in
                Self.session(&req); try req.content.encode(["name": "renamed"])
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok); XCTAssertEqual(try res.content.decode(JFrogResponse.self).name, "renamed")
            })
            try await app.test(.DELETE, Self.item, beforeRequest: Self.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent); XCTAssertEqual(res.body.readableBytes, 0)
            })
            let actions = await audit.all().map(\.action)
            XCTAssertTrue(actions.isEmpty)
            let checks = await store.checks(); XCTAssertEqual(checks, [false])
        }
    }

    func testAllRoutesRequireSessionAndMapNotFound() async throws {
        for (method, path) in [(HTTPMethod.POST, Self.root), (.GET, Self.root), (.GET, Self.item), (.PATCH, Self.item), (.DELETE, Self.item),
                               (.POST, Self.item + "/test-connection"), (.POST, Self.item + "/sync"), (.GET, Self.item + "/sync"), (.GET, Self.item + "/config")] {
            for authenticated in [false, true] {
                try await withApp(store: Store(error: .notFound), authenticated: authenticated) { app, _, _ in
                    try await app.test(method, path, beforeRequest: { req in
                        Self.session(&req)
                        if method == .POST && path == Self.root { try req.content.encode(Self.input) }
                        else if method == .PATCH || method == .POST { try req.content.encode([String: String]()) }
                    }, afterResponse: { res async in
                        XCTAssertEqual(res.status, authenticated ? .notFound : .unauthorized, "\(method) \(path)")
                        XCTAssertEqual(res.headers.contentType?.description, "application/problem+json")
                    })
                }
            }
        }
    }

    func testConfigUsesStoredConnectionWithoutToken() async throws {
        let store = Store()
        try await withApp(store: store) { app, _, _ in
            try await app.test(.GET, Self.item + "/config", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let body = try res.content.decode([String: String].self)
                XCTAssertEqual(Set(body.keys), ["registries", "credentialHint"])
                let connection = try JFrogConfigGenerator.Connection(baseURL: Self.input.baseURL, authReference: Self.input.authReference.reference())
                XCTAssertEqual(body["registries"], String(decoding: try JFrogConfigGenerator.registries(for: connection).serialized(), as: UTF8.self))
                XCTAssertEqual(body["credentialHint"], JFrogConfigGenerator.credentialHint(for: connection))
                let json = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(body["registries"]).utf8)) as? [String: Any]
                XCTAssertEqual((json?["registries"] as? [String: Any])?["[default]"] as? [String: String], ["url": Self.input.baseURL])
                XCTAssertFalse(res.body.string.contains("\"token\":"))
                XCTAssertNil(body["mirrors"])
            })
            let checks = await store.checks()
            XCTAssertEqual(checks, [false])
        }
    }

    func testConfigOtherOrganizationAndMissingIntegrationReturnNotFound() async throws {
        for path in ["api/orgs/\(UUID())/integrations/jfrog/\(Self.integrationID)/config", Self.root + "/\(UUID())/config"] {
            try await withApp { app, _, _ in
                try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async in
                    XCTAssertEqual(res.status, .notFound)
                    XCTAssertEqual(res.headers.contentType?.description, "application/problem+json")
                })
            }
        }
    }

    func testDuplicateAndInvalidInputs() async throws {
        try await withApp(store: Store(error: .nameTaken)) { app, _, _ in
            try await app.test(.POST, Self.root, beforeRequest: { req in Self.session(&req); try req.content.encode(Self.input) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            try await app.test(.PATCH, Self.item, beforeRequest: { req in Self.session(&req); try req.content.encode(["name": "dup"]) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
        for url in ["http://acme.jfrog.io", "https://127.0.0.1", "https://secret@acme.jfrog.io"] {
            try await withApp { app, _, _ in
                let input = JFrogInput(name: "acme", baseURL: url, repositoryKey: "swift", storeType: .virtual, authReference: Self.input.authReference)
                try await app.test(.POST, Self.root, beforeRequest: { req in Self.session(&req); try req.content.encode(input) },
                                   afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
                try await app.test(.PATCH, Self.item, beforeRequest: { req in Self.session(&req); try req.content.encode(["baseURL": url]) },
                                   afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
            }
        }
        try await withApp { app, _, _ in
            let reference = JFrogAuthReferenceDTO(kind: "serverSecretID", identifier: "secret-id")
            let input = JFrogInput(name: "acme", baseURL: Self.input.baseURL, repositoryKey: "swift", storeType: .virtual, authReference: reference)
            try await app.test(.POST, Self.root, beforeRequest: { req in Self.session(&req); try req.content.encode(input) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
            try await app.test(.PATCH, Self.item, beforeRequest: { req in Self.session(&req); try req.content.encode(["authReference": reference]) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testProbeBranchesAndTokenNeverLeaks() async throws {
        let secret = "unique-one-shot-test-token"
        for (status, expectedOutcome) in [(JFrogProbeResult.Status.ok, AuditOutcome.success), (.unauthorized, .denied),
                                          (.forbidden, .denied), (.unreachable, .failure), (.blocked, .denied), (.unexpected, .failure)] {
            let store = Store(); let probe = Probe(status)
            try await withApp(store: store, probe: probe) { app, audit, logs in
                try await app.test(.POST, Self.item + "/test-connection", beforeRequest: { req in
                    Self.session(&req); try req.content.encode(JFrogProbeRequest(token: secret))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertFalse(res.body.string.contains(secret))
                    let result = try res.content.decode(JFrogProbeResult.self)
                    XCTAssertEqual(result.status, status)
                    XCTAssertTrue(res.body.string.contains("detail"))
                })
                let leaked = await audit.leaks(secret); XCTAssertFalse(leaked)
                let records = await audit.all(); XCTAssertEqual(records.count, 1)
                XCTAssertFalse(String(reflecting: records).contains(secret))
                XCTAssertEqual(records.first?.subject, Self.integrationID.uuidString)
                XCTAssertEqual(records.first?.action, "jfrog.connection-tested")
                XCTAssertEqual(records.first?.outcome, expectedOutcome)
                XCTAssertFalse(logs.text().isEmpty)
                XCTAssertFalse(logs.text().contains(secret))
                let received = await probe.receivedToken(); XCTAssertEqual(received, secret)
                let checks = await store.checks(); XCTAssertEqual(checks, [true])
            }
        }
    }

    func testProbeWithoutTokenDoesNotResolveClientReference() async throws {
        let probe = Probe(.ok)
        try await withApp(probe: probe) { app, _, _ in
            try await app.test(.POST, Self.item + "/test-connection", beforeRequest: { req in
                Self.session(&req); try req.content.encode([String: String]())
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let result = try res.content.decode(JFrogProbeResult.self)
                XCTAssertTrue(result.reachable); XCTAssertNil(result.authenticated)
            })
            let received = await probe.receivedToken(); XCTAssertNil(received)
        }
    }

    func testSyncPlaceholderAndOwnerGate() async throws {
        let store = Store()
        try await withApp(store: store) { app, audit, _ in
            try await app.test(.POST, Self.item + "/sync", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertEqual(try res.content.decode(JFrogSyncResponse.self).state, .stubComplete)
            })
            try await app.test(.GET, Self.item + "/sync", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode(JFrogSyncResponse.self).state, .idle)
            })
            let checks = await store.checks(); XCTAssertEqual(checks, [true, false])
            let records = await audit.all(); XCTAssertEqual(records.map(\.action), ["jfrog.sync-requested"])
            XCTAssertEqual(records.map(\.outcome), [.requested])
        }
    }

    func testPatchKeepsStoredReferenceKindTheAPICannotCreate() throws {
        let org = UUID()
        let stored = try JFrogIntegration(organizationID: org, name: "n", baseURL: "https://acme.jfrog.io/artifactory/api/swift/k",
                                          repositoryKey: "k", storeType: .virtual, authReference: .serverSecretID("sec-1"))
        // 인증 참조를 건드리지 않는 수정: 저장된 종류(serverSecretID)가 그대로 남는다.
        let rename = JFrogPatch(name: "renamed", baseURL: nil, repositoryKey: nil, storeType: nil, authReference: nil)
        let kept = try rename.merging(stored).model(org: org, keeping: stored.authReference)
        XCTAssertEqual(kept.name, "renamed")
        XCTAssertEqual(kept.authReference, .serverSecretID("sec-1"))
        // API 로 그 종류를 새로 지정하는 것은 여전히 거부한다.
        let set = JFrogPatch(name: nil, baseURL: nil, repositoryKey: nil, storeType: nil,
                             authReference: .init(kind: "serverSecretID", identifier: "sec-2"))
        XCTAssertThrowsError(try set.merging(stored).model(org: org))
    }

    func testNameLengthIsBounded() throws {
        func input(_ name: String) -> JFrogInput {
            JFrogInput(name: name, baseURL: "https://acme.jfrog.io/artifactory/api/swift/k", repositoryKey: "k",
                       storeType: .virtual, authReference: .init(kind: "environmentVariable", identifier: "T"))
        }
        XCTAssertNoThrow(try input(String(repeating: "n", count: JFrogInput.maxNameLength)).model(org: UUID()))
        XCTAssertThrowsError(try input(String(repeating: "n", count: JFrogInput.maxNameLength + 1)).model(org: UUID()))
        // 결합 문자를 붙인 이름은 글자 수로는 1이지만 저장되는 크기는 그렇지 않다 — 스칼라 수로 거부한다.
        let combining = "n" + String(repeating: "\u{0301}", count: JFrogInput.maxNameLength)
        XCTAssertEqual(combining.count, 1)
        XCTAssertThrowsError(try input(combining).model(org: UUID()))
    }

    func testPatchRejectsExplicitNulls() throws {
        let decoder = JSONDecoder()
        // 생략한 필드는 «바꾸지 않음».
        let partial = try decoder.decode(JFrogPatch.self, from: Data(#"{"name":"renamed"}"#.utf8))
        XCTAssertEqual(partial.name, "renamed")
        XCTAssertNil(partial.baseURL)
        // null 은 생략과 다르다 — 계약 위반이므로 디코딩에서 거부한다.
        for body in [#"{"baseURL":null}"#, #"{"authReference":null}"#, #"{"name":null,"repositoryKey":"k"}"#, #"{"storeType":null}"#] {
            XCTAssertThrowsError(try decoder.decode(JFrogPatch.self, from: Data(body.utf8)), body)
        }
    }
}
