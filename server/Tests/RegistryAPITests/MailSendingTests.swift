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

    func testRecentIssuanceSuppressesResendWithinCooldown() async throws {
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
            let beforeIssue = try await RecoveryAdmissionWorker.recentlyIssued(userID: id, purpose: .passwordReset, on: app.db, now: now)
            XCTAssertFalse(beforeIssue)
            try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: .passwordReset,
                tokenHash: String(repeating: "a", count: 64), targetEmail: user.email, clock: { now })
            let withinCooldown = try await RecoveryAdmissionWorker.recentlyIssued(userID: id, purpose: .passwordReset, on: app.db, now: now.addingTimeInterval(59))
            XCTAssertTrue(withinCooldown)
            let otherPurpose = try await RecoveryAdmissionWorker.recentlyIssued(userID: id, purpose: .emailVerification, on: app.db, now: now)
            XCTAssertFalse(otherPurpose)
            let afterCooldown = try await RecoveryAdmissionWorker.recentlyIssued(userID: id, purpose: .passwordReset, on: app.db, now: now.addingTimeInterval(61))
            XCTAssertFalse(afterCooldown)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }
}
