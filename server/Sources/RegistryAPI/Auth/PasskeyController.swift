import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor
import WebAuthn

/// Browser-native WebAuthn. UV is mandatory: a passkey assertion is the second-factor equivalent.
struct PasskeyController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api", "account", "passkeys")
        account.post("options", use: registrationOptions)
        account.post(use: register)
        account.delete(":passkeyID", use: delete)
        let login = routes.grouped(AccountSecurityBoundary(), DashboardCSRFGuard()).grouped("api", "auth", "passkey")
        login.post("options", use: authenticationOptions)
        login.post(use: authenticate)
    }
    struct Registration: Decodable, Sendable { let name: String; let currentPassword: String?; let credential: RegistrationCredential }
    struct Assertion: Decodable, Sendable { let credential: AuthenticationCredential }
    struct ClientEnvelope: Decodable {
        struct Response: Decodable { let clientDataJSON: String }
        let id: String
        let response: Response
    }
    struct ClientData: Decodable { let challenge: String }
    struct RegistrationOptions: Content {
        struct RP: Content { let id: String; let name: String }
        struct UserInfo: Content { let id: String; let name: String; let displayName: String }
        struct Algorithm: Content { let type: String; let alg: Int }
        struct Selection: Content { let residentKey: String; let userVerification: String; let requireResidentKey: Bool }
        struct Descriptor: Content { let type: String; let id: String }
        let challenge: String
        let rp: RP
        let user: UserInfo
        let pubKeyCredParams: [Algorithm]
        let timeout: Int
        let attestation: String
        let authenticatorSelection: Selection
        let excludeCredentials: [Descriptor]
    }
    struct AuthenticationOptions: Content { let challenge: String; let rpId: String; let timeout: Int; let userVerification: String }

    func configuration(_ req: Request, registering: Bool = false) throws -> (String, String) {
        do {
            let origins: DashboardOrigins
            if let configured = req.application.dashboardOrigins {
                origins = configured
            } else {
                guard let configured = try DashboardOrigins.configured(production: req.application.environment == .production) else { throw Abort(.serviceUnavailable) }
                origins = configured
            }
            let hosts = req.headers[.host]
            guard hosts.count <= 1 else { throw Abort(.badRequest) }
            let origin = try origins.select(host: hosts.first, registering: registering)
            guard let host = URLComponents(string: origin.absoluteString)?.host else { throw Abort(.serviceUnavailable) }
            return (origin.absoluteString, host.lowercased())
        } catch DashboardOrigins.Failure.unknownHost {
            throw Abort(.forbidden)
        } catch DashboardOrigins.Failure.legacyExpired, DashboardOrigins.Failure.legacyRegistration {
            throw Abort(.conflict)
        } catch let abort as any AbortError {
            throw abort
        } catch {
            throw Abort(.serviceUnavailable)
        }
    }
    func manager(_ req: Request, registering: Bool = false) throws -> WebAuthnManager {
        let (origin, host) = try configuration(req, registering: registering)
        return WebAuthnManager(configuration: .init(relyingPartyID: host, relyingPartyName: "Swift Registry", relyingPartyOrigin: origin))
    }
    static func base64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func decode(_ string: String) throws -> Data {
        guard string.utf8.count <= 32_768, string.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { throw Abort(.badRequest) }
        let value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: value + String(repeating: "=", count: (4 - value.count % 4) % 4)) else { throw Abort(.badRequest) }
        return data
    }
    func issueChallenge(_ req: Request, userID: UUID?, purpose: String) async throws -> (String, String) {
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        let challenge = Self.base64(TOTP.newSecret()), binding = tokens.generate().plaintext
        try await AuthenticationChallenge.query(on: req.db).filter(\.$expiresAt < Date()).delete()
        let row = AuthenticationChallenge()
        row.$user.id = userID; row.tokenHash = tokens.hash(challenge)
        row.bindingHash = tokens.hash(binding + (purpose == "register" ? (req.cookies[SessionCookie.name]?.string ?? "") : ""))
        row.purpose = purpose; row.expiresAt = Date().addingTimeInterval(300); row.attempts = 0
        try await row.create(on: req.db)
        return (challenge, binding)
    }
    func registrationOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let (_, host) = try configuration(req, registering: true)
        let actor = try OrgController.actor(req)
        let body = try req.content.decode(AccountController.Reauthentication.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(actor.userID, on: tx)
            try await AccountSecurityStore.reauthenticate(user, currentPassword: body.currentPassword, passwords: passwords)
        }
        let keys = try await UserPasskey.query(on: req.db).filter(\.$user.$id == actor.userID).filter(\.$relyingPartyID == host).all()
        let (challenge, binding) = try await issueChallenge(req, userID: actor.userID, purpose: "register")
        let options = RegistrationOptions(challenge: challenge, rp: .init(id: host, name: "Swift Registry"),
            user: .init(id: Self.base64(Data(actor.userID.uuidString.utf8)), name: actor.email, displayName: actor.name),
            pubKeyCredParams: [.init(type: "public-key", alg: -7), .init(type: "public-key", alg: -257)], timeout: 300_000,
            attestation: "none", authenticatorSelection: .init(residentKey: "required", userVerification: "required", requireResidentKey: true),
            excludeCredentials: keys.map { .init(type: "public-key", id: $0.credentialID) })
        return try optionsResponse(req, options: options, binding: binding)
    }
    func authenticationOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let (_, host) = try configuration(req)
        let (challenge, binding) = try await issueChallenge(req, userID: nil, purpose: "authenticate")
        return try optionsResponse(req, options: AuthenticationOptions(challenge: challenge, rpId: host, timeout: 300_000, userVerification: "required"), binding: binding)
    }
    func optionsResponse<T: Content>(_ req: Request, options: T, binding: String) throws -> Response {
        let response = Response(status: .ok)
        try response.content.encode(options)
        response.cookies["swr_passkey"] = AccountController.pendingCookie(binding, secure: req.application.environment == .production)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
    /// Consumes before verification, even when verification fails. Cookie binds the ceremony to this browser/session.
    func consume(_ req: Request, purpose: String, userID: UUID?) async throws -> (ClientEnvelope, [UInt8]) {
        struct Envelope: Decodable { let credential: ClientEnvelope }
        let envelope = try req.content.decode(Envelope.self).credential
        let client = try JSONDecoder().decode(ClientData.self, from: Self.decode(envelope.response.clientDataJSON))
        let bytes = try Self.decode(client.challenge)
        guard bytes.count == 32, let tokens = req.application.tokenHasher, let binding = req.cookies["swr_passkey"]?.string else { throw Abort(.unauthorized) }
        let hash = tokens.hash(client.challenge)
        let bound = tokens.hash(binding + (purpose == "register" ? (req.cookies[SessionCookie.name]?.string ?? "") : ""))
        let valid = try await req.db.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            _ = try await sql.raw("SELECT id FROM authentication_challenges WHERE token_hash = \(bind: hash) FOR UPDATE").all()
            guard let row = try await AuthenticationChallenge.query(on: tx).filter(\.$tokenHash == hash).first() else { return false }
            guard row.purpose == purpose, row.$user.id == userID, TokenHasher.constantTimeEquals(row.bindingHash, bound) else { return false }
            let valid = row.expiresAt > Date()
            try await row.delete(on: tx)
            return valid
        }
        guard valid else { throw Abort(.unauthorized) }
        return (envelope, Array(bytes))
    }
    func register(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let webAuthn = try manager(req, registering: true)
        let (_, relyingPartyID) = try configuration(req, registering: true)
        let reauthentication = try req.content.decode(AccountController.Reauthentication.self)
        let userID = try OrgController.actor(req).userID
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            try await AccountSecurityStore.reauthenticate(user, currentPassword: reauthentication.currentPassword, passwords: passwords)
        }
        let body = try req.content.decode(Registration.self)
        let (envelope, challenge) = try await consume(req, purpose: "register", userID: userID)
        let credentialID = Self.base64(try Self.decode(envelope.id))
        let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Abort(.unprocessableEntity) }
        do {
            let credential = try await webAuthn.finishRegistration(challenge: challenge, credentialCreationData: body.credential,
                requireUserVerification: true, confirmCredentialIDNotRegisteredYet: { _ in
                    try await UserPasskey.query(on: req.db).filter(\.$credentialID == credentialID).first() == nil
                })
            try await req.db.transaction { tx in
                let user = try await AccountSecurityStore.lockUser(userID, on: tx)
                try await AccountSecurityStore.reauthenticate(user, currentPassword: body.currentPassword, passwords: passwords)
                let key = UserPasskey()
                key.$user.id = userID; key.credentialID = credentialID; key.publicKey = Data(credential.publicKey)
                key.relyingPartyID = relyingPartyID
                key.signCount = Int64(credential.signCount); key.name = name; key.createdAt = Date()
                try await key.create(on: tx)
                try await AccountSecurityStore.audit("account.passkey.added", user: user, on: tx)
            }
        } catch { throw Abort(.unauthorized) }
        await AccountController.securityNotice(req)
        return .created
    }
    func authenticate(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Assertion.self)
        let (envelope, challenge) = try await consume(req, purpose: "authenticate", userID: nil)
        let credentialID = Self.base64(try Self.decode(envelope.id))
        let (_, relyingPartyID) = try configuration(req)
        guard let candidate = try await UserPasskey.query(on: req.db).filter(\.$credentialID == credentialID).filter(\.$relyingPartyID == relyingPartyID).first(),
              let tokens = req.application.tokenHasher else { throw Abort(.unauthorized) }
        let generated = tokens.generate(), expires = Date().addingTimeInterval(SessionCookie.ttl)
        let webAuthn = try manager(req)
        let actor: AuthenticatedActor
        do {
            actor = try await req.db.transaction { tx in
                let user = try await AccountSecurityStore.lockUser(candidate.$user.id, on: tx)
                let emergency = try await SSOLoginPolicy.emergencyOwner(user.requireID(), on: tx)
                guard !emergency else { throw SSOLoginPolicy.denied() }
                guard let key = try await UserPasskey.find(candidate.id, on: tx), key.credentialID == credentialID, key.relyingPartyID == relyingPartyID,
                      let count = UInt32(exactly: key.signCount) else { throw Abort(.unauthorized) }
                let verified = try webAuthn.finishAuthentication(credential: body.credential, expectedChallenge: challenge,
                    credentialPublicKey: Array(key.publicKey), credentialCurrentSignCount: count, requireUserVerification: true)
                key.signCount = Int64(verified.newSignCount); key.lastUsedAt = Date()
                try await key.update(on: tx)
                return try await AccountSecurityStore.issue(.init(userID: user.requireID(), tokenHash: generated.hash, expiresAt: expires), user: user, on: tx)
            }
        } catch { throw Abort(.unauthorized) }
        return try AuthController.sessionResponse(req, actor: actor, token: generated.plaintext, expires: expires)
    }
    func delete(_ req: Request) async throws -> HTTPStatus {
        let userID = try OrgController.actor(req).userID
        guard let raw = req.parameters.get("passkeyID"), let id = UUID(uuidString: raw) else { throw Abort(.badRequest) }
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let key = try await UserPasskey.find(id, on: tx), key.$user.id == userID else { throw Abort(.notFound) }
            let count = try await UserPasskey.query(on: tx).filter(\.$user.$id == userID).count()
            guard count > 1 || user.passwordHash != nil else { throw Abort(.conflict) }
            try await key.delete(on: tx)
            try await AccountSecurityStore.audit("account.passkey.deleted", user: user, on: tx)
        }
        return .noContent
    }
}
