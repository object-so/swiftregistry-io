import NIOCore
import NIOPosix
import NIOSSL
import NIOTLS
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

enum MailConfigurationError: Error, Equatable { case unknownProvider, missingSetting(String), invalidSetting(String) }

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
            // 같은 사용자·용도의 검사와 발급을 직렬화한다(다중 인스턴스 포함). 동시 중복은 대기하지 않고 버린다.
            // 풀은 이벤트 루프당 연결이 하나이므로 검사와 발급은 잠금을 잡은 tx로만 하고, 메일은 커밋한 뒤 연결을 놓고 보낸다.
            let issued: AccountActionDelivery.Issued? = try await database.transaction { tx in
                guard let sql = tx as? any SQLDatabase else { return nil }
                struct Locked: Decodable { let locked: Bool }
                // 잠금이 이미 잡혀 있으면 같은 요청이 처리 중이므로 기다리지 않고 버린다(커넥션 적체 방지).
                guard try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "account-action:\(id.uuidString):\(purpose.rawValue)"))) AS locked").first(decoding: Locked.self)?.locked == true else { return nil }
                guard try await Self.allowsIssue(userID: id, purpose: purpose, on: tx) else { return nil }
                return try await delivery.issue(userID: id, email: user.email, purpose: purpose, locale: "ko", using: .init(database: tx))
            }
            if let issued { try await delivery.dispatch(issued) }
        } catch {
            logger.warning("계정 메일 발송 실패: \(String(describing: type(of: error)))")
        }
    }

    /// 10분 안에 발급한 미사용 링크가 있거나 1시간 안에 5번 발급했으면 다시 보내지 않는다(DB 기준).
    /// 발송에 실패한 토큰은 폐기되므로 바로 다시 요청할 수 있고, 시간당 횟수에는 포함된다.
    static func allowsIssue(userID: UUID, purpose: AccountActionPurpose, on database: any Database, now: Date = Date()) async throws -> Bool {
        let recent = AccountActionToken.query(on: database).filter(\.$user.$id == userID).filter(\.$purpose == purpose)
        let lastHour = try await recent.filter(\.$issuedAt > now.addingTimeInterval(-3600)).all()
        return lastHour.count < hourlyLimit
            && !lastHour.contains { $0.consumedAt == nil && $0.issuedAt > now.addingTimeInterval(-cooldown) }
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
        return SMTPMailSender(settings: try SMTPSettings.resolved(), from: settings.from ?? "", group: app.eventLoopGroup)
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

struct SMTPSettings: Sendable {
    enum TLS: String, Sendable { case starttls, tls }
    let host: String
    let port: Int
    let tls: TLS
    let username: String
    let password: String

    // IP literals omit SNI; NIOSSL still validates the peer IP against certificate SANs.
    var tlsServerHostname: String? {
        (try? SocketAddress(ipAddress: host, port: port)) == nil ? host : nil
    }

    static func resolved(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> Self {
        guard let host = environment["SMTP_HOST"], !host.isEmpty,
              host.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), !host.contains("/")
        else { throw MailConfigurationError.missingSetting("SMTP_HOST") }
        guard let port = Int(environment["SMTP_PORT"] ?? "587"), (1...65535).contains(port) else {
            throw MailConfigurationError.invalidSetting("SMTP_PORT")
        }
        guard let tls = TLS(rawValue: environment["SMTP_TLS"] ?? "starttls") else {
            throw MailConfigurationError.invalidSetting("SMTP_TLS")
        }
        guard let username = try secretEnv("SMTP_USERNAME", environment: environment), !username.contains("\0") else {
            throw MailConfigurationError.missingSetting("SMTP_USERNAME")
        }
        guard environment["SMTP_PASSWORD_FILE"]?.isEmpty == false,
              let password = try secretEnv("SMTP_PASSWORD", environment: environment), !password.contains("\0") else {
            throw MailConfigurationError.missingSetting("SMTP_PASSWORD_FILE")
        }
        return Self(host: host, port: port, tls: tls, username: username, password: password)
    }
}

struct SMTPMailSender: MailSending {
    let settings: SMTPSettings
    let from: String
    let group: any EventLoopGroup

    func send(to: String, subject: String, text: String) async throws {
        try MailMessage.validate(to: to, subject: subject, text: text)
        do {
            try MailMessage.validate(to: from, subject: subject, text: text)
            var tlsConfiguration = TLSConfiguration.makeClientConfiguration()
            tlsConfiguration.certificateVerification = .fullVerification
            let tls = try NIOSSLContext(configuration: tlsConfiguration)
            let loop = group.next()
            let completion = loop.makePromise(of: Void.self)
            let session = SMTPSession(settings: settings, tls: tls, from: from, to: to,
                                      message: Self.message(from: from, to: to, subject: subject, text: text), completion: completion)
            let connection = ClientBootstrap(group: loop).connectTimeout(.seconds(10))
                .channelInitializer { [settings] channel in
                    do {
                        if settings.tls == .tls {
                            try channel.pipeline.syncOperations.addHandler(NIOSSLClientHandler(context: tls, serverHostname: settings.tlsServerHostname))
                        }
                        try channel.pipeline.syncOperations.addHandler(session)
                        return channel.eventLoop.makeSucceededVoidFuture()
                    } catch { return channel.eventLoop.makeFailedFuture(error) }
                }.connect(host: settings.host, port: settings.port)
            connection.whenFailure { _ in session.fail() }
            let channel = try await connection.get()
            do {
                try await completion.futureResult.get()
                try? await channel.close().get()
            } catch {
                try? await channel.close().get()
                throw error
            }
        } catch { throw MailMessageError.unavailable }
    }

    static func data(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n").map { $0.hasPrefix(".") ? "." + $0 : $0 }
            .joined(separator: "\r\n") + "\r\n.\r\n"
    }

    static func message(from: String, to: String, subject: String, text: String,
                        date: Date = Date(), id: String = UUID().uuidString) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        // Each encoded-word stays below RFC 2047's 75-character limit, without splitting UTF-8 scalars.
        var words: [String] = []
        var chunk = ""
        for scalar in subject.unicodeScalars {
            if chunk.utf8.count + scalar.utf8.count > 42 {
                words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?="); chunk = ""
            }
            chunk.unicodeScalars.append(scalar)
        }
        if !chunk.isEmpty { words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=") }
        let canonicalText = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let body = Data(canonicalText.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return "From: <\(from)>\r\nTo: <\(to)>\r\nSubject: \(words.joined(separator: "\r\n "))\r\n"
            + "Date: \(formatter.string(from: date))\r\nMessage-ID: <\(id)@swiftregistry.io>\r\n"
            + "MIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(body)"
    }
}

/// All mutable state is confined to the channel event loop. Replies and credentials never enter errors/logs.
private final class SMTPSession: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer
    enum State { case greeting, ehlo, starttls, handshake, secureEHLO, plain, login, username, authenticated, mail, recipient, data, sent, quit }
    let settings: SMTPSettings
    let tls: NIOSSLContext
    let from: String
    let to: String
    let message: String
    let completion: EventLoopPromise<Void>
    var state: State = .greeting
    var bytes: [UInt8] = []
    var lines: [String] = []
    var replyCode: Int?
    var timer: Scheduled<Void>?
    var finished = false
    var tlsEstablished = false

    init(settings: SMTPSettings, tls: NIOSSLContext, from: String, to: String, message: String, completion: EventLoopPromise<Void>) {
        self.settings = settings; self.tls = tls; self.from = from; self.to = to
        self.message = message; self.completion = completion
    }

    func channelActive(context: ChannelHandlerContext) {
        arm(context)
        context.fireChannelActive()
    }

    func arm(_ context: ChannelHandlerContext) {
        timer?.cancel()
        let channel = context.channel
        timer = context.eventLoop.scheduleTask(in: .seconds(10)) {
            self.fail()
            channel.close(promise: nil)
        }
    }

    func fail() {
        guard !finished else { return }
        finished = true; timer?.cancel(); completion.fail(MailMessageError.unavailable)
    }

    func channelInactive(context: ChannelHandlerContext) { fail(); context.fireChannelInactive() }
    func errorCaught(context: ChannelHandlerContext, error: any Error) { fail(); context.close(promise: nil) }
    func handlerRemoved(context: ChannelHandlerContext) { timer?.cancel() }

    func write(_ command: String, state: State, context: ChannelHandlerContext) {
        self.state = state; arm(context)
        var buffer = context.channel.allocator.buffer(capacity: command.utf8.count)
        buffer.writeString(command)
        context.writeAndFlush(wrapOutboundOut(buffer), promise: nil)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let tlsEvent = event as? TLSUserEvent, case .handshakeCompleted = tlsEvent {
            tlsEstablished = true
            if state == .handshake {
                write("EHLO swiftregistry.io\r\n", state: .secureEHLO, context: context)
            }
        }
        context.fireUserInboundEventTriggered(event)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard !finished else { return }
        bytes.append(contentsOf: unwrapInboundIn(data).readableBytesView)
        guard bytes.count <= 65_536 else { fail(); context.close(promise: nil); return }
        while let end = bytes.indices.dropLast().first(where: { bytes[$0] == 13 && bytes[$0 + 1] == 10 }) {
            let line = Array(bytes[..<end]); bytes.removeFirst(end + 2)
            guard line.count >= 4, line.count <= 512, line.prefix(3).allSatisfy({ (48...57).contains($0) }),
                  let code = Int(String(decoding: line.prefix(3), as: UTF8.self)),
                  replyCode == nil || replyCode == code, line[3] == 32 || line[3] == 45, lines.count < 100 else {
                fail(); context.close(promise: nil); return
            }
            replyCode = code
            lines.append(String(decoding: line.dropFirst(4), as: UTF8.self).uppercased())
            if line[3] == 32 {
                let reply = lines; lines = []; replyCode = nil
                do { try advance(code: code, lines: reply, context: context) }
                catch { fail(); context.close(promise: nil); return }
            }
        }
    }

    func advance(code: Int, lines: [String], context: ChannelHandlerContext) throws {
        func require(_ codes: Int...) throws {
            guard codes.contains(code) else { throw MailMessageError.unavailable }
        }
        switch state {
        case .greeting:
            try require(220)
            write("EHLO swiftregistry.io\r\n", state: settings.tls == .tls ? .secureEHLO : .ehlo, context: context)
        case .ehlo:
            try require(250)
            guard lines.contains("STARTTLS") else { throw MailMessageError.unavailable }
            write("STARTTLS\r\n", state: .starttls, context: context)
        case .starttls:
            try require(220)
            guard bytes.isEmpty else { throw MailMessageError.unavailable }
            state = .handshake; arm(context)
            try context.pipeline.syncOperations.addHandler(NIOSSLClientHandler(context: tls, serverHostname: settings.tlsServerHostname), position: .first)
        case .secureEHLO:
            try require(250)
            guard tlsEstablished else { throw MailMessageError.unavailable }
            let auth = lines.filter { $0.hasPrefix("AUTH ") || $0.hasPrefix("AUTH=") }.joined(separator: " ")
                .replacingOccurrences(of: "=", with: " ").split(separator: " ")
            if auth.contains("PLAIN") {
                let token = Data("\0\(settings.username)\0\(settings.password)".utf8).base64EncodedString()
                write("AUTH PLAIN \(token)\r\n", state: .plain, context: context)
            } else if auth.contains("LOGIN") {
                write("AUTH LOGIN\r\n", state: .login, context: context)
            } else { throw MailMessageError.unavailable }
        case .plain:
            if code == 334 {
                write(Data("\0\(settings.username)\0\(settings.password)".utf8).base64EncodedString() + "\r\n", state: .authenticated, context: context)
            } else {
                try require(235)
                write("MAIL FROM:<\(from)>\r\n", state: .mail, context: context)
            }
        case .login:
            try require(334)
            write(Data(settings.username.utf8).base64EncodedString() + "\r\n", state: .username, context: context)
        case .username:
            try require(334)
            write(Data(settings.password.utf8).base64EncodedString() + "\r\n", state: .authenticated, context: context)
        case .authenticated:
            try require(235)
            write("MAIL FROM:<\(from)>\r\n", state: .mail, context: context)
        case .mail:
            try require(250)
            write("RCPT TO:<\(to)>\r\n", state: .recipient, context: context)
        case .recipient:
            try require(250, 251)
            write("DATA\r\n", state: .data, context: context)
        case .data:
            try require(354)
            write(SMTPMailSender.data(message), state: .sent, context: context)
        case .sent:
            try require(250)
            write("QUIT\r\n", state: .quit, context: context)
        case .quit:
            try require(221)
            finished = true; timer?.cancel(); completion.succeed(())
        case .handshake:
            throw MailMessageError.unavailable
        }
    }
}
