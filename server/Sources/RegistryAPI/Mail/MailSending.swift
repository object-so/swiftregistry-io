import Fluent
import SQLKit
import Foundation
import RegistryCore
import SotoSESv2
import Vapor

/// 운영 메일 전송 경계(#545). 구현은 입력 검증 실패와 전송 실패를 구분하지 않고 오류 내용을 노출하지 않는다.
protocol MailSending: Sendable {
    func send(to: String, subject: String, text: String) async throws
}

extension MailpitSender: MailSending {}

enum MailMessageError: Error, Equatable, Sendable { case invalidMessage, unavailable }

enum MailMessage {
    /// MailpitSender와 같은 경계: 정규화된 주소, 제어문자 없는 200바이트 이하 제목, 16KB 이하 본문.
    static func validate(to: String, subject: String, text: String) throws {
        guard to == EmailNormalization.normalize(to), EmailNormalization.isValid(to),
              !to.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !subject.isEmpty, subject.utf8.count <= 200,
              !subject.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !text.isEmpty, text.utf8.count <= 16_384, !text.contains("\0")
        else { throw MailMessageError.invalidMessage }
    }
}

/// `MAIL_PROVIDER=ses`: SESv2 SendEmail. 자격 증명은 `SES_ACCESS_KEY_ID(_FILE)`/`SES_SECRET_ACCESS_KEY(_FILE)`.
struct SESMailSender: MailSending {
    let ses: SESv2
    let from: String

    func send(to: String, subject: String, text: String) async throws {
        try MailMessage.validate(to: to, subject: subject, text: text)
        let request = SESv2.SendEmailRequest(
            content: .init(simple: .init(body: .init(text: .init(charset: "UTF-8", data: text)),
                                         subject: .init(charset: "UTF-8", data: subject))),
            destination: .init(toAddresses: [to]),
            fromEmailAddress: from)
        do { _ = try await ses.sendEmail(request) }
        catch { throw MailMessageError.unavailable }
    }
}

enum MailProvider: String, Sendable { case ses, smtp, mailpit, disabled }

enum MailConfigurationError: Error, Equatable { case unknownProvider, missingSetting(String), smtpNotAvailable }

struct MailSettings: Sendable, Equatable {
    let provider: MailProvider
    let from: String?
    let appOrigin: String?

    /// 운영 기본값은 disabled다(명시적으로 고른 제공자만 켠다).
    static func resolved(_ get: (String) -> String?) throws -> MailSettings {
        let raw = get("MAIL_PROVIDER").flatMap { $0.isEmpty ? nil : $0 } ?? "disabled"
        guard let provider = MailProvider(rawValue: raw) else { throw MailConfigurationError.unknownProvider }
        let settings = MailSettings(provider: provider, from: get("MAIL_FROM"), appOrigin: get("APP_ORIGIN"))
        if provider != .disabled {
            guard settings.from?.isEmpty == false else { throw MailConfigurationError.missingSetting("MAIL_FROM") }
            guard settings.appOrigin?.isEmpty == false else { throw MailConfigurationError.missingSetting("APP_ORIGIN") }
        }
        return settings
    }
}

/// 사용자에게 보내는 계정 메일 문구. 링크 외 사용자 데이터는 넣지 않는다.
enum AccountActionCopy {
    static func subject(_ purpose: AccountActionPurpose) -> String {
        purpose == .passwordReset ? "[Swift Registry] 비밀번호 재설정" : "[Swift Registry] 이메일 인증"
    }

    static func text(_ purpose: AccountActionPurpose, link: URL) -> String {
        let action = purpose == .passwordReset ? "비밀번호를 재설정하려면" : "이메일 주소를 인증하려면"
        let ttl = purpose == .passwordReset ? "1시간" : "24시간"
        return """
        \(action) 아래 링크를 여세요. 링크는 \(ttl) 동안 한 번만 쓸 수 있습니다.

        \(link.absoluteString)

        요청하지 않았다면 이 메일을 무시하세요.
        """
    }
}

/// 요청 경로에서는 접수만 하고, 계정 조회와 발송은 백그라운드에서 한다(계정 열거 방지).
/// 새 토큰은 이전 토큰을 무효화하므로, 익명 재요청이 정상 링크를 계속 깨뜨리지 못하게 발급 간격과 횟수를 제한한다.
struct RecoveryAdmissionWorker: Sendable {
    static let cooldown: TimeInterval = 600
    static let hourlyLimit = 5

    let database: any Database
    let delivery: AccountActionDelivery
    let logger: Logger

    func admit(_ admission: AccountRecoveryAdmission) {
        Task.detached { await run(admission) }
    }

    func run(_ admission: AccountRecoveryAdmission) async {
        do {
            let user: User?
            let purpose: AccountActionPurpose
            switch admission {
            case let .passwordReset(email):
                user = try await User.query(on: database).filter(\.$email == email).first()
                purpose = .passwordReset
            case let .emailVerification(userID):
                user = try await User.find(userID, on: database)
                purpose = .emailVerification
            }
            guard let user, let id = user.id else { return }
            // 같은 사용자·용도의 검사와 발급을 직렬화한다(다중 인스턴스 포함). 동시 중복은 대기하지 않고 버린다. 발급 트랜잭션은 사용자 행 잠금만 쓰므로 충돌하지 않는다.
            try await database.transaction { tx in
                guard let sql = tx as? any SQLDatabase else { return }
                struct Locked: Decodable { let locked: Bool }
                // 잠금이 이미 잡혀 있으면 같은 요청이 처리 중이므로 기다리지 않고 버린다(커넥션 적체 방지).
                guard try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "account-action:\(id.uuidString):\(purpose.rawValue)")) AS locked").first(decoding: Locked.self)?.locked == true else { return }
                guard try await Self.allowsIssue(userID: id, purpose: purpose, on: database) else { return }
                try await delivery.deliver(userID: id, email: user.email, purpose: purpose, locale: "ko")
            }
        } catch {
            logger.warning("계정 메일 발송 실패: \(String(describing: type(of: error)))")
        }
    }

    /// 10분 안에 발급했거나 1시간 안에 5번 발급했으면 다시 보내지 않는다(DB 기준).
    static func allowsIssue(userID: UUID, purpose: AccountActionPurpose, on database: any Database, now: Date = Date()) async throws -> Bool {
        let recent = AccountActionToken.query(on: database).filter(\.$user.$id == userID).filter(\.$purpose == purpose)
        let lastHour = try await recent.copy().filter(\.$issuedAt > now.addingTimeInterval(-3600)).all(\.$issuedAt)
        return lastHour.count < hourlyLimit && !lastHour.contains { $0 > now.addingTimeInterval(-cooldown) }
    }
}

func makeMailSender(_ app: Application, settings: MailSettings) throws -> (any MailSending)? {
    switch settings.provider {
    case .disabled:
        return nil
    case .mailpit:
        return try MailpitSender(baseURL: Environment.get("MAILPIT_URL") ?? "http://mailpit:8025",
                                 from: settings.from ?? "", environment: app.environment)
    case .smtp:
        throw MailConfigurationError.smtpNotAvailable
    case .ses:
        let provider = try S3Settings.resolveCredentialProvider(accessKey: try secretEnv("SES_ACCESS_KEY_ID"),
                                                                secretKey: try secretEnv("SES_SECRET_ACCESS_KEY"))
        let client = AWSClient(credentialProvider: provider)
        app.lifecycle.use(AWSClientShutdownHandler(client: client))
        let region = Region(rawValue: S3Settings.nonEmptyEnv("SES_REGION") ?? "ap-northeast-2")
        return SESMailSender(ses: SESv2(client: client, region: region), from: settings.from ?? "")
    }
}

/// 메일 제공자가 있으면 계정 복구·이메일 인증을 활성화한다. 없으면 기존처럼 비활성(503)으로 둔다.
func configureAccountRecovery(_ app: Application) throws {
    let settings = try MailSettings.resolved { Environment.get($0) }
    guard let sender = try makeMailSender(app, settings: settings) else {
        app.logger.notice("메일 제공자 비활성(MAIL_PROVIDER=disabled) — 계정 복구 메일을 보내지 않습니다.")
        return
    }
    app.invitationMailSender = sender
    guard let hasher = app.tokenHasher, let passwords = app.passwordHasher else {
        throw MailConfigurationError.missingSetting("TOKEN_HASH_PEPPER")
    }
    let links = try AccountActionLinks(appOrigin: settings.appOrigin ?? "", production: app.environment == .production)
    let delivery = AccountActionDelivery(actions: .init(database: app.db), tokens: hasher, links: links) { message in
        try await sender.send(to: message.recipient, subject: AccountActionCopy.subject(message.purpose),
                              text: AccountActionCopy.text(message.purpose, link: message.link))
    }
    let worker = RecoveryAdmissionWorker(database: app.db, delivery: delivery, logger: app.logger)
    app.accountRecoveryFactory = { req in
        FluentAccountRecoveryService(actions: .init(database: req.db), tokens: hasher, passwords: passwords,
                                     admit: { worker.admit($0) })
    }
    app.logger.notice("계정 복구 메일 활성화: provider=\(settings.provider.rawValue)")
}
