import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// 메일 제공자 설정, 메시지 경계, 복구 접수의 재발송 방지(#545).
final class MailSendingTests: XCTestCase {
    private func settings(_ values: [String: String]) throws -> MailSettings {
        try MailSettings.resolved { values[$0] }
    }

    func testProviderDefaultsToDisabledAndRejectsUnknownValues() throws {
        XCTAssertEqual(try settings([:]).provider, .disabled)
        XCTAssertEqual(try settings(["MAIL_PROVIDER": ""]).provider, .disabled)
        XCTAssertThrowsError(try settings(["MAIL_PROVIDER": "sendgrid"])) {
            XCTAssertEqual($0 as? MailConfigurationError, .unknownProvider)
        }
    }

    func testEnabledProviderRequiresSenderAndLinkOrigin() throws {
        XCTAssertThrowsError(try settings(["MAIL_PROVIDER": "ses", "APP_ORIGIN": "https://swiftregistry.io"])) {
            XCTAssertEqual($0 as? MailConfigurationError, .missingSetting("MAIL_FROM"))
        }
        XCTAssertThrowsError(try settings(["MAIL_PROVIDER": "ses", "MAIL_FROM": "no-reply@swiftregistry.io"])) {
            XCTAssertEqual($0 as? MailConfigurationError, .missingSetting("APP_ORIGIN"))
        }
        let ses = try settings(["MAIL_PROVIDER": "ses", "MAIL_FROM": "no-reply@swiftregistry.io", "APP_ORIGIN": "https://swiftregistry.io"])
        XCTAssertEqual(ses.provider, .ses)
    }

    func testSMTPProviderUsesTheSharedSenderAndOriginRequirements() throws {
        let smtp = try settings(["MAIL_PROVIDER": "smtp", "MAIL_FROM": "no-reply@swiftregistry.io",
                                 "APP_ORIGIN": "https://swiftregistry.io"])
        XCTAssertEqual(smtp.provider, .smtp)
        XCTAssertThrowsError(try settings(["MAIL_PROVIDER": "smtp", "APP_ORIGIN": "https://swiftregistry.io"])) {
            XCTAssertEqual($0 as? MailConfigurationError, .missingSetting("MAIL_FROM"))
        }
    }

    func testMessageValidationRejectsHeaderInjectionAndOversizedBodies() {
        XCTAssertNoThrow(try MailMessage.validate(to: "a@example.com", subject: "제목", text: "본문"))
        XCTAssertThrowsError(try MailMessage.validate(to: "a@example.com", subject: "x\r\nBcc: b@example.com", text: "본문"))
        XCTAssertThrowsError(try MailMessage.validate(to: "A@Example.com", subject: "제목", text: "본문"))
        XCTAssertThrowsError(try MailMessage.validate(to: "a@example.com", subject: "제목", text: String(repeating: "x", count: 16_385)))
        XCTAssertThrowsError(try MailMessage.validate(to: "a@example.com", subject: "", text: "본문"))
    }

    func testCopyCarriesOnlyTheLinkAndPurposeLifetime() throws {
        let link = try XCTUnwrap(URL(string: "https://swiftregistry.io/ko/reset-password#token=swr_abc"))
        let text = AccountActionCopy.text(.passwordReset, link: link)
        XCTAssertTrue(text.contains(link.absoluteString))
        XCTAssertTrue(text.contains("1시간"))
        XCTAssertTrue(AccountActionCopy.text(.emailVerification, link: link).contains("24시간"))
        XCTAssertNoThrow(try MailMessage.validate(to: "a@example.com", subject: AccountActionCopy.subject(.passwordReset), text: text))
    }

    func testIssuanceIsLimitedByCooldownAndHourlyCap() async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Mail admission PostgreSQL integration tests are not enabled.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let user = User(email: "cooldown@example.test", name: "c", passwordHash: nil)
            try await user.create(on: app.db)
            let id = try user.requireID()
            let now = Date()
            let store = FluentAccountActionStore(database: app.db)
            func allows(_ purpose: AccountActionPurpose, at offset: TimeInterval) async throws -> Bool {
                try await RecoveryAdmissionWorker.allowsIssue(userID: id, purpose: purpose, on: app.db, now: now.addingTimeInterval(offset))
            }
            func issue(at offset: TimeInterval, digit: Character) async throws {
                try await store.issue(userID: id, purpose: .passwordReset, tokenHash: String(repeating: digit, count: 64),
                                      targetEmail: user.email, clock: { now.addingTimeInterval(offset) })
            }
            let beforeIssue = try await allows(.passwordReset, at: 0)
            XCTAssertTrue(beforeIssue)
            try await issue(at: 0, digit: "a")
            let withinCooldown = try await allows(.passwordReset, at: 599)
            XCTAssertFalse(withinCooldown)
            let otherPurpose = try await allows(.emailVerification, at: 0)
            XCTAssertTrue(otherPurpose)
            let afterCooldown = try await allows(.passwordReset, at: 601)
            XCTAssertTrue(afterCooldown)
            // 1시간에 5번 발급하면 쿨다운이 지나도 막는다.
            for (step, digit) in zip(1...4, "bcde") { try await issue(at: TimeInterval(step * 601), digit: digit) }
            let atHourlyLimit = try await allows(.passwordReset, at: 5 * 601)
            XCTAssertFalse(atHourlyLimit)
            // 발송에 실패해 폐기한 토큰은 재발송 간격을 만들지 않지만 시간당 횟수에는 남는다.
            struct SendFailure: Error {}
            let outbox = Outbox(), hasher = try TokenHasher(pepper: "mail-retry-fixture-pepper")
            func worker(failing: Bool) throws -> RecoveryAdmissionWorker {
                let delivery = AccountActionDelivery(actions: store, tokens: hasher, links: try AccountActionLinks(appOrigin: "https://app.example.test")) {
                    await outbox.append($0)
                    if failing { throw SendFailure() }
                }
                return RecoveryAdmissionWorker(database: app.db, delivery: delivery, logger: app.logger)
            }
            for failing in [true, false, false] { try await worker(failing: failing).run(.emailVerification(userID: id)) }
            let attempts = await outbox.messages.count
            XCTAssertEqual(attempts, 2)
            try await AccountActionToken.query(on: app.db).filter(\.$purpose == .emailVerification).set(\.$consumedAt, to: Date()).update()
            for _ in 0..<5 { try await worker(failing: true).run(.emailVerification(userID: id)) }
            let capped = await outbox.messages.count
            XCTAssertEqual(capped, RecoveryAdmissionWorker.hourlyLimit)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }

    /// 접수부터 발송까지 실제 SQL로 실행한다. 접수 경로는 응답이 항상 202라서 실패가 로그에만 남는다.
    func testAdmissionIssuesAndSendsOneUsableLinkPerPurpose() async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Mail admission PostgreSQL integration tests are not enabled.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let user = User(email: "admission@example.test", name: "a", passwordHash: nil)
            try await user.create(on: app.db)
            let hasher = try TokenHasher(pepper: "mail-admission-fixture-pepper"), outbox = Outbox()
            let database = app.db
            let delivery = AccountActionDelivery(actions: .init(database: database), tokens: hasher,
                                                 links: try AccountActionLinks(appOrigin: "https://app.example.test")) { await outbox.append($0) }
            let worker = RecoveryAdmissionWorker(database: database, delivery: delivery, logger: app.logger)
            // 같은 요청이 동시에, 또 재발송 간격 안에 다시 들어와도 용도마다 한 통만 보낸다.
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<4 { group.addTask { await worker.run(.passwordReset(email: "admission@example.test")) } }
            }
            await worker.run(.passwordReset(email: "admission@example.test"))
            await worker.run(.emailVerification(userID: try user.requireID()))
            await worker.run(.passwordReset(email: "unknown@example.test"))
            let sent = await outbox.messages
            XCTAssertEqual(sent.map(\.purpose), [.passwordReset, .emailVerification])
            XCTAssertEqual(Set(sent.map(\.recipient)), ["admission@example.test"])
            for message in sent {
                let token = try XCTUnwrap(message.link.fragment?.split(separator: "=").last.map(String.init))
                let stored = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == hasher.hash(token)).first()
                XCTAssertEqual(stored?.purpose, message.purpose)
                XCTAssertNil(stored?.consumedAt)
            }
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }
}

private actor Outbox {
    private(set) var messages: [AccountActionMessage] = []
    func append(_ message: AccountActionMessage) { messages.append(message) }
}
