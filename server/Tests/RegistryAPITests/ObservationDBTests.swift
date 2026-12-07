import Fluent
import FluentPostgresDriver
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class ObservationDBTests: XCTestCase {
    private let at = ISO8601DateFormatter().date(from: "2026-11-03T12:00:00Z")!
    private struct Fixture { let org: UUID; let owner: UUID; let member: UUID; let package: RegistryCore.Package }
    private func withDB(_ body: (Application, Fixture) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Observation PostgreSQL tests require an explicitly disposable DATABASE_URL.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            app.tokenHasher = try TokenHasher(pepper: "observation-db-fixture")
            configureSessionStore(app)
            configureMirrorStore(app)
            app.publishAuthenticatorFactory = { req in PublishTokenAuthenticator(db: req.db, hasher: req.application.tokenHasher, envToken: nil) }
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: ObservationController()); try app.register(collection: MirrorController())
            let org = try Organization(name: "Observation", slug: "observe-test"); try await org.create(on: app.db)
            let owner = User(email: "observe-owner@example.com", name: "Owner"); try await owner.create(on: app.db)
            let member = User(email: "observe-member@example.com", name: "Member"); try await member.create(on: app.db)
            let orgID = try org.requireID(), ownerID = try owner.requireID(), memberID = try member.requireID()
            try await Membership(userID: ownerID, organizationID: orgID, role: .owner).create(on: app.db)
            try await Membership(userID: memberID, organizationID: orgID, role: .member).create(on: app.db)
            let scope = PackageScope(organizationID: orgID, scope: try Scope("observe")); try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"), visibility: .public)
            try await package.create(on: app.db)
            try await body(app, Fixture(org: orgID, owner: ownerID, member: memberID, package: package))
            // Revert the scope CHECK before deleting tables; remove test mirror tokens first.
            try await Token.query(on: app.db).delete()
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await Token.query(on: app.db).delete(); try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func release(_ app: Application, _ fixture: Fixture, version: String = "1.0.0") async throws -> Release {
        let release = Release(packageID: try fixture.package.requireID(), version: try SemanticVersion(version))
        try await release.create(on: app.db); return release
    }
    private func artifact(_ app: Application, _ release: Release, bytes: Int = 100) async throws -> Artifact {
        let artifact = try Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: String(repeating: "a", count: 64), byteSize: bytes,
            storageKey: "observe/tool/\(release.version)/source-archive-\(String(repeating: "a", count: 64)).zip")
        try await artifact.create(on: app.db); return artifact
    }
    private func session(_ app: Application, user: UUID) async throws -> String {
        let tokens = try XCTUnwrap(app.tokenHasher), token = tokens.generate()
        // HTTP 경로(실제 시각)와 고정 clock 저장소 양쪽에서 유효하도록 둘 중 늦은 시각 기준으로 만료를 둔다.
        let expiresAt = max(Date(), at).addingTimeInterval(3600)
        try await Session(userID: user, tokenHash: token.hash, expiresAt: expiresAt).create(on: app.db)
        return token.plaintext
    }
    private func hook(_ app: Application, _ fixture: Fixture) async throws -> WebhookView {
        let at = at
        return try await ObservationStore(database: app.db, now: { at }).saveHook(org: fixture.org, caller: fixture.owner, id: nil,
            input: .init(url: "https://hooks.example.com/registry", events: ObservationEvent.allCases.map(\.rawValue), enabled: true), tokens: XCTUnwrap(app.tokenHasher))
    }
    func testAnalyticsUTCWindowsAggregationAndMemberPermission() async throws {
        let at = at
        try await withDB { app, f in
            let release = try await self.release(app, f), artifact = try await self.artifact(app, release)
            let ledger = FluentTransferLedger(database: app.db)
            for date in ["2026-11-01T23:59:59Z", "2026-11-02T00:00:00Z", "2026-11-03T00:00:00Z", "2026-10-31T23:59:59Z", "2026-11-04T00:00:00Z"] {
                try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: ISO8601DateFormatter().date(from: date)!)
            }
            let store = ObservationStore(database: app.db, now: { at })
            let result = try await store.analytics(org: f.org, caller: f.member, days: 3)
            XCTAssertEqual(result.days.map(\.date), ["2026-11-01", "2026-11-02", "2026-11-03"])
            XCTAssertEqual(result.days.map(\.downloads), [1, 1, 1]); XCTAssertEqual(result.days.map(\.bytes), [100, 100, 100])
            XCTAssertEqual(result.top.first?.downloads, 3); XCTAssertEqual(result.top.first?.version, "1.0.0")
            do { _ = try await store.analytics(org: UUID(), caller: f.owner, days: 3); XCTFail("Cross tenant access") } catch { XCTAssertEqual(error as? OrgStoreError, .notFound) }
            let cookie = try await self.session(app, user: f.member)
            try await app.test(.GET, "/api/orgs/\(f.org)/analytics?days=0", beforeRequest: { $0.headers.add(name: "Cookie", value: "swr_session=" + cookie) }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .badRequest)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(response.body.readableBytesView))
                XCTAssertEqual(problem.status, 400)
            })
            do { _ = try await store.security(org: f.org, caller: f.member); XCTFail("Member security access") } catch { XCTAssertEqual(error as? OrgStoreError, .notFound) }
            let security = try await store.security(org: f.org, caller: f.owner)
            XCTAssertEqual(security.activeSessions, 1)
            XCTAssertEqual(security.unsignedReleaseRatio, 1)
            XCTAssertEqual(security.scans.first?.status, "not_scanned")
        }
    }
    func testAnalyticsTopTenIsOrderedByPackageVersionDownloadCounts() async throws {
        let at = at
        try await withDB { app, f in
            let ledger = FluentTransferLedger(database: app.db)
            for index in 1...12 {
                let release = try await self.release(app, f, version: "1.0.\(index)")
                let artifact = try await self.artifact(app, release)
                for _ in 0..<index { try await ledger.record(storageKey: artifact.storageKey, requester: UUID().uuidString, at: at) }
            }
            let result = try await ObservationStore(database: app.db, now: { at }).analytics(org: f.org, caller: f.member, days: 1)
            XCTAssertEqual(result.top.count, 10)
            XCTAssertEqual(result.top.map(\.downloads), Array(stride(from: Int64(12), through: 3, by: -1)))
            XCTAssertEqual(result.top.first?.version, "1.0.12")
            XCTAssertEqual(result.days.first?.downloads, 78)
        }
    }

    func testOSVFakeResponseReplacementIdempotencyAndMissingInformation() async throws {
        let at = at
        try await withDB { app, f in
            let release = try await self.release(app, f)
            let missing = try await self.release(app, f, version: "2.0.0")
            let document = ReleaseDependencyDocument(); document.$release.id = try release.requireID()
            document.content = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio","state":{"version":"2.0.0"}}],"version":2}"#
            try await document.create(on: app.db)
            let fake = FakeOSV(), job = OSVScanJob(client: fake, now: { at })
            try await JobScheduler.run(job, on: app.db, at: at)
            try await JobScheduler.run(job, on: app.db, at: at.addingTimeInterval(86_400))
            let rows = try await VulnerabilityFinding.query(on: app.db).all()
            XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.osvID, "GHSA-fixture"); XCTAssertEqual(rows.first?.fetchedAt, at)
            let calls = await fake.calls
            XCTAssertEqual(calls.count, 2); XCTAssertEqual(calls.first?.first?.url, "https://github.com/apple/swift-nio")
            let status = try await ReleaseScanStatus.query(on: app.db).filter(\.$release.$id == missing.requireID()).first()
            XCTAssertEqual(status?.status, "no_dependency_information")
            XCTAssertFalse(OSVScanJob.enabled { _ in nil })
        }
    }
    func testOSVQueriesAfterSchedulerCommit() async throws {
        let at = at
        try await withDB { app, f in
            let probeID = DatabaseID(string: "observation-commit-probe")
            let url = try XCTUnwrap(ProcessInfo.processInfo.environment["DATABASE_URL"])
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: probeID, isDefault: false)
            let release = try await self.release(app, f)
            let document = ReleaseDependencyDocument()
            document.$release.id = try release.requireID()
            document.content = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio","state":{"version":"2.0.0"}}],"version":2}"#
            try await document.create(on: app.db)
            let probe = OSVCommitProbe(database: app.db(probeID))
            let job = OSVScanJob(client: probe, now: { at })

            let ran = try await JobScheduler.run(job, on: app.db, at: at)
            XCTAssertTrue(ran)
            let observations = await probe.observations
            XCTAssertEqual(observations, [1], "The provider should see the committed scheduler claim")
        }
    }

    func testOSVFailedLookupPreservesFindingsAndCanRetrySameDay() async throws {
        let at = at
        try await withDB { app, f in
            let release = try await self.release(app, f)
            let document = ReleaseDependencyDocument()
            document.$release.id = try release.requireID()
            document.content = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio","state":{"version":"2.0.0"}}],"version":2}"#
            try await document.create(on: app.db)
            let good = FakeOSV()
            let failed = FakeOSV(shouldFail: true)
            let initial = OSVScanJob(client: good, now: { at })
            let ran = try await JobScheduler.run(initial, on: app.db, at: at)
            XCTAssertTrue(ran)

            let nextDay = at.addingTimeInterval(86_400)
            let outage = OSVScanJob(client: failed, now: { nextDay })
            do {
                _ = try await JobScheduler.run(outage, on: app.db, at: nextDay)
                XCTFail("Expected the lookup failure to propagate")
            } catch OSVFailure.invalidResponse {}
            let preserved = try await VulnerabilityFinding.query(on: app.db).all()
            XCTAssertEqual(preserved.map(\.osvID), ["GHSA-fixture"])
            XCTAssertEqual(preserved.first?.fetchedAt, at)

            let retry = nextDay.addingTimeInterval(60)
            let recovered = OSVScanJob(client: good, now: { retry })
            let retried = try await JobScheduler.run(recovered, on: app.db, at: retry)
            XCTAssertTrue(retried)
            let findings = try await VulnerabilityFinding.query(on: app.db).all()
            XCTAssertEqual(findings.map(\.osvID), ["GHSA-fixture"])
            XCTAssertEqual(findings.first?.fetchedAt, retry)
        }
    }

    func testSchedulerLeaseMigrationPreservesExistingJobRuns() async throws {
        let at = at
        try await withDB { app, _ in
            let initial = JobRun()
            initial.job = "osv-scan"
            initial.periodKey = "tick:\(Int64(floor(at.timeIntervalSince1970 / 86_400)))"
            initial.completedAt = at
            try await initial.create(on: app.db)
            let id = try initial.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await AddScheduledJobLease().revert(on: app.db)
            let legacy = try await sql.raw("""
                SELECT id, job, period_key, completed_at FROM job_runs WHERE id = \(bind: id)
                """).first()
            let persisted = try XCTUnwrap(legacy)
            XCTAssertEqual(try persisted.decode(column: "job", as: String.self), initial.job)
            XCTAssertEqual(try persisted.decode(column: "period_key", as: String.self), initial.periodKey)
            XCTAssertEqual(try persisted.decode(column: "completed_at", as: Date.self), at)

            try await AddScheduledJobLease().prepare(on: app.db)
            let current = try await JobRun.find(id, on: app.db)
            let restored = try XCTUnwrap(current)
            XCTAssertEqual(restored.completedAt, at)
            XCTAssertNil(restored.leaseID)
            XCTAssertNil(restored.leaseExpiresAt)
            let probe = FakeOSV()
            let job = OSVScanJob(client: probe, now: { at })
            let ran = try await JobScheduler.run(job, on: app.db, at: at)
            XCTAssertFalse(ran, "A completed pre-upgrade job must not be sent again")
        }
    }

    func testOSVActiveLeaseBlocksNextPeriodUntilProviderCompletes() async throws {
        let at = at
        try await withDB { app, f in
            let release = try await self.release(app, f)
            let document = ReleaseDependencyDocument()
            document.$release.id = try release.requireID()
            document.content = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio","state":{"version":"2.0.0"}}],"version":2}"#
            try await document.create(on: app.db)

            let gate = HoldingOSV()
            let db = app.db
            let first = OSVScanJob(client: gate, now: { at })
            let running = Task {
                defer { gate.finishStarting() }
                return try await JobScheduler.run(first, on: db, at: at)
            }
            defer { gate.unblock(); running.cancel() }
            var started = gate.started.makeAsyncIterator()
            guard let _ = await started.next() else {
                _ = try await running.value
                return XCTFail("The first scan did not reach the provider")
            }

            let nextPeriod = at.addingTimeInterval(86_400)
            let observer = FakeOSV()
            let next = OSVScanJob(client: observer, now: { nextPeriod })
            let overlapped = try await JobScheduler.run(next, on: db, at: nextPeriod)
            XCTAssertFalse(overlapped)
            let blockedCalls = await observer.calls
            XCTAssertTrue(blockedCalls.isEmpty)

            gate.unblock()
            let completed = try await running.value
            XCTAssertTrue(completed)
            let ran = try await JobScheduler.run(next, on: db, at: nextPeriod)
            XCTAssertTrue(ran)
            let allowedCalls = await observer.calls
            XCTAssertEqual(allowedCalls.count, 1)
        }
    }

    func testExpiredOSVClaimIsReplacedAndOldOwnerCannotWrite() async throws {
        let at = at
        try await withDB { app, f in
            _ = try await self.release(app, f)
            let owner = UUID()
            let stale = JobRun()
            stale.job = "osv-scan"
            stale.periodKey = "tick:\(Int64(floor(at.timeIntervalSince1970 / 86_400)))"
            stale.completedAt = at
            stale.leaseID = owner
            stale.leaseExpiresAt = Date().addingTimeInterval(-60)
            try await stale.create(on: app.db)
            let staleID = try stale.requireID()
            let oldLease = ScheduledJobLease(database: app.db, id: staleID, owner: owner)
            let job = OSVScanJob(client: FakeOSV(), now: { at })

            let ran = try await JobScheduler.run(job, on: app.db, at: at)
            XCTAssertTrue(ran)
            let claims = try await JobRun.query(on: app.db).filter(\.$job == "osv-scan").all()
            XCTAssertEqual(claims.count, 1)
            let completed = try XCTUnwrap(claims.first)
            XCTAssertNil(completed.leaseID)
            XCTAssertNil(completed.leaseExpiresAt)
            XCTAssertNotEqual(completed.id, staleID)
            do {
                try await oldLease.transaction { _ in XCTFail("The old owner must not enter the result transaction") }
                XCTFail("Expected the old claim to be rejected")
            } catch ScheduledJobLeaseError.expired {}
        }
    }

    func testWebhookSecretOnceQueueSignatureRetriesAndDisable() async throws {
        let at = at
        try await withDB { app, f in
            let created = try await self.hook(app, f), plaintext = try XCTUnwrap(created.secret)
            let tokens = try XCTUnwrap(app.tokenHasher)
            XCTAssertEqual(Data(base64Encoded: plaintext)?.count, 32)
            let persistedRow = try await OrganizationWebhook.find(created.id, on: app.db)
            let persisted = try XCTUnwrap(persistedRow)
            XCTAssertNotEqual(persisted.encryptedSecret, Data(plaintext.utf8))
            XCTAssertEqual(try tokens.openWebhook(persisted.encryptedSecret, webhookID: created.id), Data(base64Encoded: plaintext))
            let listed = try await ObservationStore(database: app.db).hooks(org: f.org, caller: f.owner)
            XCTAssertNil(listed.first?.secret)
            let fake = FakeWebhook(status: 500)
            for sequence in 0..<2 {
                try await ObservationEvents.enqueue(org: f.org, event: .releasePublished, key: "release-\(sequence)", payload: "{}", on: app.db, at: at)
                for attempt in 0..<6 {
                    let time = at.addingTimeInterval(Double(sequence * 12_000 + attempt * 2_000))
                    let job = WebhookDeliveryJob(sender: fake, tokens: tokens, now: { time })
                    try await JobScheduler.run(job, on: app.db, at: time)
                }
            }
            let disabledRow = try await OrganizationWebhook.find(created.id, on: app.db)
            let disabled = try XCTUnwrap(disabledRow)
            XCTAssertFalse(disabled.enabled); XCTAssertEqual(disabled.failureCount, 10)
            let calls = await fake.calls
            XCTAssertEqual(calls.count, 10)
            let retryCounts = Dictionary(grouping: calls, by: \.deliveryID).values.map(\.count).sorted()
            XCTAssertEqual(retryCounts, [4, 6])
            XCTAssertEqual(calls.first?.signature, WebhookSignature.header(body: Data("{}".utf8), secret: try XCTUnwrap(Data(base64Encoded: plaintext))))
            let deliveries = try await WebhookDelivery.query(on: app.db).all()
            XCTAssertTrue(deliveries.allSatisfy { $0.status == "failed" && $0.attempts <= 6 })
        }
    }
    func testPublishEnqueuesOnceOnlyAfterSuccessfulPersistence() async throws {
        try await withDB { app, f in
            _ = try await self.hook(app, f)
            let coordinates = PublishCoordinates(scope: try Scope("observe"), name: try PackageName("tool"), version: try SemanticVersion("1.0.0"))
            let token = try Token(organizationID: f.org, userID: f.owner, name: "publish",
                                  tokenHash: XCTUnwrap(app.tokenHasher).generate().hash, scopes: [.write])
            try await token.create(on: app.db)
            try await TokenPackageAccess(organizationID: f.org, scopeID: f.package.$scope.id,
                                         packageID: f.package.requireID(), tokenID: token.requireID(), permission: .publish).create(on: app.db)
            let input = try PublishInput(coordinates: coordinates, identity: .init(tokenID: token.requireID(), userID: f.owner,
                organizationID: f.org, scopes: [.write]), checksum: String(repeating: "a", count: 64), byteSize: 123,
                storageKey: "observe/tool/1.0.0/source-archive-\(String(repeating: "a", count: 64)).zip",
                manifests: ExtractedPackage(defaultManifest: .init(filename: "Package.swift", content: "// swift-tools-version: 6.0\nimport PackageDescription", swiftToolsVersion: nil, isDefault: true), versionedManifests: []))
            let store = FluentPublishStore(database: app.db)
            _ = try await store.publish(input, storingArchive: {})
            do { _ = try await store.publish(input, storingArchive: {}); XCTFail("Duplicate publish") } catch {}
            let events = try await NotificationEvent.query(on: app.db).all(), deliveries = try await WebhookDelivery.query(on: app.db).all()
            XCTAssertEqual(events.count, 1); XCTAssertEqual(events.first?.event, "release.published")
            XCTAssertEqual(deliveries.count, 1); XCTAssertTrue(deliveries.first?.payload.contains("releaseID") == true)
        }
    }
    func testWebhookAndMailSendAfterSchedulerCommit() async throws {
        let at = at
        try await withDB { app, f in
            let probeID = DatabaseID(string: "notification-commit-probe")
            let url = try XCTUnwrap(ProcessInfo.processInfo.environment["DATABASE_URL"])
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: probeID, isDefault: false)
            _ = try await self.hook(app, f)
            let store = ObservationStore(database: app.db, now: { at })
            _ = try await store.setPreferences(org: f.org, caller: f.owner, values: [.init(event: "release.published", email: true)])
            try await ObservationEvents.enqueue(org: f.org, event: .releasePublished, key: "commit-probe", payload: "{}", on: app.db, at: at)

            let probe = NotificationCommitProbe(database: app.db(probeID))
            let tokens = try XCTUnwrap(app.tokenHasher)
            let webhook = WebhookDeliveryJob(sender: probe, tokens: tokens, now: { at })
            let mail = NotificationEmailJob(sender: probe, now: { at })
            try await JobScheduler.run(webhook, on: app.db, at: at)
            try await JobScheduler.run(mail, on: app.db, at: at)

            let observations = await probe.rows
            XCTAssertEqual(observations, ["webhook-delivery": 1, "notification-email": 1])
        }
    }

    func testPolicyAlertMailRequiresCurrentOwnerAndDeduplicatesRetries() async throws {
        let at = at
        try await withDB { app, f in
            let store = ObservationStore(database: app.db, now: { at })
            let event = ObservationEvent.supplyChainPolicyAlert
            let preference = NotificationSetting(event: event.rawValue, email: true)
            let memberPreferences = try await store.preferences(org: f.org, caller: f.member)
            XCTAssertFalse(memberPreferences.contains { $0.event == event.rawValue })
            do {
                _ = try await store.setPreferences(org: f.org, caller: f.member, values: [preference])
                XCTFail("Only owners can subscribe to supply-chain email")
            } catch OrgStoreError.notFound {}

            _ = try await self.hook(app, f)
            _ = try await store.setPreferences(org: f.org, caller: f.owner, values: [preference])
            for _ in 0..<2 {
                try await ObservationEvents.enqueue(org: f.org, event: event, key: "same-result", payload: "{}", on: app.db, at: at)
            }
            let hooks = try await WebhookDelivery.query(on: app.db).all()
            XCTAssertEqual(hooks.map(\.event), [event.rawValue])
            let membership = try await Membership.query(on: app.db).filter(\.$user.$id == f.owner).first()
            let owner = try XCTUnwrap(membership)
            owner.role = .member
            try await owner.update(on: app.db)
            let fake = FakeNotificationMail()
            try await JobScheduler.run(NotificationEmailJob(sender: fake, now: { at }), on: app.db, at: at)
            let sent = await fake.sent
            XCTAssertEqual(sent, 0)
            let rows = try await NotificationEmailDelivery.query(on: app.db).all()
            XCTAssertEqual(rows.map(\.status), ["suppressed"])
        }
    }

    func testDisabledPreferenceSuppressesAlreadyQueuedMail() async throws {
        let at = at
        try await withDB { app, f in
            let store = ObservationStore(database: app.db, now: { at })
            _ = try await store.setPreferences(org: f.org, caller: f.owner, values: [.init(event: "release.published", email: true)])
            try await ObservationEvents.enqueue(org: f.org, event: .releasePublished, key: "release", payload: "{}", on: app.db, at: at)
            _ = try await store.setPreferences(org: f.org, caller: f.owner, values: [.init(event: "release.published", email: false)])
            let fake = FakeNotificationMail()
            let job = NotificationEmailJob(sender: fake, now: { at })
            try await JobScheduler.run(job, on: app.db, at: at)
            let sent = await fake.sent
            XCTAssertEqual(sent, 0)
            let rows = try await NotificationEmailDelivery.query(on: app.db).all()
            XCTAssertEqual(rows.map(\.status), ["suppressed"])
            try await ObservationEvents.enqueue(org: f.org, event: .releasePublished, key: "release-2", payload: "{}", on: app.db, at: at)
            let count = try await NotificationEmailDelivery.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }
    func testNotificationMailRetryRespectsBackoffAndPersistsAttempt() async throws {
        let at = at
        try await withDB { app, f in
            let store = ObservationStore(database: app.db, now: { at })
            _ = try await store.setPreferences(org: f.org, caller: f.owner, values: [.init(event: "release.published", email: true)])
            try await ObservationEvents.enqueue(org: f.org, event: .releasePublished, key: "mail-retry", payload: "{}",
                                                on: app.db, at: at)
            let sender = RetryNotificationMail()
            for seconds in [0, 60, 120, 180] {
                let time = at.addingTimeInterval(Double(seconds))
                let job = NotificationEmailJob(sender: sender, now: { time })
                try await JobScheduler.run(job, on: app.db, at: time)
                let row = try await NotificationEmailDelivery.query(on: app.db).first()
                let delivery = try XCTUnwrap(row)
                let sent = await sender.count
                switch seconds {
                case 0:
                    XCTAssertEqual(delivery.status, "pending")
                    XCTAssertEqual(delivery.attempts, 1)
                    XCTAssertEqual(delivery.nextAttemptAt, at.addingTimeInterval(60))
                    XCTAssertEqual(sent, 1)
                case 60, 120:
                    XCTAssertEqual(delivery.status, "pending")
                    XCTAssertEqual(delivery.attempts, 2)
                    XCTAssertEqual(delivery.nextAttemptAt, at.addingTimeInterval(180))
                    XCTAssertEqual(sent, 2)
                default:
                    XCTAssertEqual(delivery.status, "delivered")
                    XCTAssertEqual(delivery.attempts, 3)
                    XCTAssertEqual(sent, 3)
                }
            }
        }
    }

    func testExpiryAndUsageEventsDeduplicateByUTCDayAndMonthThreshold() async throws {
        let at = at
        try await withDB { app, f in
            let hasher = try XCTUnwrap(app.tokenHasher)
            try await Token(organizationID: f.org, name: "expires-soon", tokenHash: hasher.generate().hash,
                scopes: [.packageRead], expiresAt: at.addingTimeInterval(6 * 86400)).create(on: app.db)
            try await Token(organizationID: f.org, name: "not-yet", tokenHash: hasher.generate().hash,
                scopes: [.packageRead], expiresAt: at.addingTimeInterval(40 * 86400)).create(on: app.db)
            let certificate = SigningCertificateRecord()
            certificate.$organization.id = f.org; certificate.fingerprint = String(repeating: "a", count: 64)
            certificate.publicKeyFingerprint = String(repeating: "b", count: 64); certificate.subject = "Fixture"; certificate.issuer = "Fixture"
            certificate.notBefore = at.addingTimeInterval(-86400); certificate.notAfter = at.addingTimeInterval(20 * 86400)
            certificate.status = "active"; certificate.kind = "publisherSignature"; certificate.pem = "fixture-only"
            try await certificate.create(on: app.db)
            let release = try await self.release(app, f), artifact = try await self.artifact(app, release, bytes: 9_000_000_000)
            let ledger = FluentTransferLedger(database: app.db)
            try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: at)
            let job = ObservationExpiryJob(now: { at })
            try await job.run(app.db); try await job.run(app.db)
            let first = try await NotificationEvent.query(on: app.db).all()
            XCTAssertEqual(first.count, 3)
            XCTAssertEqual(Set(first.map(\.event)), ["token.expiring", "certificate.expiring", "usage.limit"])
            try await ledger.record(storageKey: artifact.storageKey, requester: UUID().uuidString, at: at)
            try await job.run(app.db)
            let crossed = try await NotificationEvent.query(on: app.db).count()
            XCTAssertEqual(crossed, 4)
            let tomorrow = at.addingTimeInterval(86400)
            try await ObservationExpiryJob(now: { tomorrow }).run(app.db)
            let nextDay = try await NotificationEvent.query(on: app.db).count()
            XCTAssertEqual(nextDay, 6)
        }
    }

    func testMirrorAdminBearerCreatesAndRejectsOtherOrgAndMissingScope() async throws {
        try await withDB { app, f in
            let hasher = try XCTUnwrap(app.tokenHasher)
            let admin = hasher.generate(), read = hasher.generate()
            try await Token(organizationID: f.org, name: "mirror", tokenHash: admin.hash, scopes: [.mirrorAdmin]).create(on: app.db)
            try await Token(organizationID: f.org, name: "read", tokenHash: read.hash, scopes: [.packageRead]).create(on: app.db)
            for (token, org, expected) in [(admin.plaintext, f.org, HTTPStatus.created), (admin.plaintext, UUID(), .forbidden), (read.plaintext, f.org, .forbidden)] {
                try await app.test(.POST, "/api/orgs/\(org)/mirrors", beforeRequest: { request in
                    request.headers.bearerAuthorization = .init(token: token)
                    request.headers.contentType = .json
                    try request.content.encode(["name": "nio", "kind": "git", "upstreamURL": "https://github.com/apple/swift-nio"])
                }, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, expected)
                    if expected == .forbidden {
                        let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(response.body.readableBytesView))
                        XCTAssertEqual(problem.status, 403)
                    }
                })
            }
        }
    }
}
private actor OSVCommitProbe: OSVQuerying {
    let database: any Database
    private(set) var observations: [Int] = []

    init(database: any Database) { self.database = database }

    func query(_ dependencies: [OSVDependency]) async throws -> [[OSVVulnerability]] {
        let claims = try await JobRun.query(on: database).filter(\.$job == "osv-scan").count()
        observations.append(claims)
        return dependencies.map { _ in [] }
    }
}
private actor HoldingOSV: OSVQuerying {
    nonisolated let started: AsyncStream<Void>
    private nonisolated let starting: AsyncStream<Void>.Continuation
    private let continueSignal: AsyncStream<Void>
    private nonisolated let continuing: AsyncStream<Void>.Continuation

    init() {
        (started, starting) = AsyncStream.makeStream()
        (continueSignal, continuing) = AsyncStream.makeStream()
    }

    func query(_ dependencies: [OSVDependency]) async throws -> [[OSVVulnerability]] {
        starting.yield(())
        var signal = continueSignal.makeAsyncIterator()
        _ = await signal.next()
        try Task.checkCancellation()
        return dependencies.map { _ in [] }
    }

    nonisolated func finishStarting() { starting.finish() }
    nonisolated func unblock() { continuing.yield(()); continuing.finish() }
}
private actor FakeOSV: OSVQuerying {
    private(set) var calls: [[OSVDependency]] = []
    private let shouldFail: Bool

    init(shouldFail: Bool = false) { self.shouldFail = shouldFail }

    func query(_ dependencies: [OSVDependency]) async throws -> [[OSVVulnerability]] {
        calls.append(dependencies)
        if shouldFail { throw OSVFailure.invalidResponse }
        return dependencies.map { _ in [.init(id: "GHSA-fixture", summary: "Fixture advisory", severity: "high")] }
    }
}
private actor FakeWebhook: WebhookSending {
    struct Call: Sendable { let signature: String; let deliveryID: UUID }
    let status: Int
    private(set) var calls: [Call] = []
    init(status: Int) { self.status = status }
    func send(url: String, event: String, body: Data, secret: Data, deliveryID: UUID) async throws -> Int {
        calls.append(.init(signature: WebhookSignature.header(body: body, secret: secret), deliveryID: deliveryID)); return status
    }
}
private actor NotificationCommitProbe: WebhookSending, MailSending {
    let database: any Database
    private(set) var rows: [String: Int] = [:]

    init(database: any Database) { self.database = database }

    func send(url: String, event: String, body: Data, secret: Data, deliveryID: UUID) async throws -> Int {
        try await observe("webhook-delivery")
        return 200
    }

    func send(to: String, subject: String, text: String) async throws {
        try await observe("notification-email")
    }

    private func observe(_ name: String) async throws {
        rows[name] = try await JobRun.query(on: database).filter(\.$job == name).count()
    }
}
private actor RetryNotificationMail: MailSending {
    private(set) var count = 0

    func send(to: String, subject: String, text: String) async throws {
        count += 1
        if count < 3 { throw MailMessageError.unavailable }
    }
}

private actor FakeNotificationMail: MailSending {
    private(set) var sent = 0
    func send(to: String, subject: String, text: String) async throws { sent += 1 }
}
