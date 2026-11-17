import Fluent
import Foundation
import RegistryCore
import Vapor
import WebAuthn

struct AccountPasskeyProofController: RouteCollection {
    struct Options: Content {
        let challenge: String
        let rpId: String
        let timeout: Int
        let userVerification: String
        let allowCredentials: [PasskeyController.RegistrationOptions.Descriptor]
    }
    struct Assertion: Decodable, Sendable { let intentID: UUID; let credential: AuthenticationCredential }
    private struct Envelope: Decodable {
        struct Credential: Decodable {
            struct Response: Decodable { let clientDataJSON: String; let userHandle: String? }
            let id: String
            let response: Response
        }
        let credential: Credential
    }
    struct Context: Codable, Sendable {
        let version: Int
        let intent: AccountCredentialController.Intent
        let sessionHash: String
        let bindingHash: String
        let origin: String
        let relyingPartyID: String
        let challenge: String
        let expiresAt: Int64
        var proofHash: String? = nil

        func seal(tokens: TokenHasher, id: UUID, userID: UUID, purpose: AccountChallengePurpose = .passkey) throws -> Data {
            guard [.passkey, .passkeyRegistration].contains(purpose),
                  (proofHash != nil) == (purpose == .passkeyRegistration) else { throw AccountActionProofStore.Failure.invalidProof }
            if let proofHash {
                guard Checksum.isSHA256Hex(proofHash), try intent.action() == .registerPasskey else { throw AccountActionProofStore.Failure.invalidProof }
            }
            let data = try JSONEncoder().encode(self)
            guard data.count <= 4068 else { throw AccountActionProofStore.Failure.invalidProof }
            return try tokens.sealAccountChallenge(data, challengeID: id, userID: userID, purpose: purpose)
        }
        static func open(_ row: AuthenticationChallenge, tokens: TokenHasher, userID: UUID,
                         intentID: UUID, binding: AccountActionBinding, relyingPartyID: String, challenge: String, now: Date,
                         purpose: AccountChallengePurpose = .passkey) throws -> Self {
            guard [.passkey, .passkeyRegistration].contains(purpose),
                  let encrypted = row.context, encrypted.count <= 4096 else { throw AccountActionProofStore.Failure.invalidProof }
            let data = try tokens.openAccountChallenge(encrypted, challengeID: row.requireID(), userID: userID, purpose: purpose)
            let value = try JSONDecoder().decode(Self.self, from: data)
            guard row.purpose == purpose.rawValue, row.$user.id == userID, (value.proofHash != nil) == (purpose == .passkeyRegistration),
                  value.version == 1, value.intent.id == intentID, try value.intent.action() == binding.action,
                  value.origin == binding.origin, value.relyingPartyID == relyingPartyID, value.challenge == challenge,
                  TokenHasher.constantTimeEquals(value.sessionHash, binding.sessionHash),
                  TokenHasher.constantTimeEquals(value.bindingHash, binding.bindingHash),
                  row.expiresAt.timeIntervalSince1970 == Double(value.expiresAt), row.expiresAt > now
            else { throw AccountActionProofStore.Failure.invalidProof }
            if let hash = value.proofHash {
                guard Checksum.isSHA256Hex(hash), try value.intent.action() == .registerPasskey else { throw AccountActionProofStore.Failure.invalidProof }
            }
            return value
        }
    }

    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard(), AccountContextGuard()).grouped("api", "account", "reauth", "passkey")
        account.post("options", use: options)
        account.post(use: verify)
    }

    func options(_ req: Request) async throws -> Response {
        do { return try await issueOptions(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.reauthentication.options.denied", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        }
    }

    private func issueOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(AccountCredentialController.Intent.self), action = try intent.action()
        let userID = try OrgController.actor(req).userID, store = try AccountCredentialController.store(req)
        let (origin, rp) = try PasskeyController().configuration(req, registering: true)
        let browser = store.tokens.generate(), challenge = PasskeyController.base64(TOTP.newSecret())
        let binding = try AccountCredentialController.binding(req, intentID: intent.id, action: action, browserToken: browser.plaintext, locale: intent.locale)
        let allowed: [PasskeyController.RegistrationOptions.Descriptor] = try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            let keys = try await UserPasskey.query(on: tx).filter(\.$user.$id == userID).filter(\.$relyingPartyID == rp).all()
            var allowed: [PasskeyController.RegistrationOptions.Descriptor] = []
            for key in keys {
                let id = try key.requireID()
                if action == .removePasskey(id) { continue }
                let source = AccountCredentialSource.passkey(id: id, relyingPartyID: rp, revision: AccountActionProofStore.passkeyRevision(key, tokens: store.tokens))
                if try await store.sourceIsUsable(source, user: user, on: tx, now: Date()) {
                    allowed.append(.init(type: "public-key", id: key.credentialID))
                }
            }
            guard !allowed.isEmpty else { throw AccountActionProofStore.Failure.invalidProof }
            let id = UUID(), expires = Int64(Date().timeIntervalSince1970.rounded(.down)) + 300
            let context = Context(version: 1, intent: intent, sessionHash: binding.sessionHash, bindingHash: binding.bindingHash,
                origin: origin, relyingPartyID: rp, challenge: challenge, expiresAt: expires)
            let row = AuthenticationChallenge()
            row.id = id; row.$user.id = userID; row.tokenHash = store.tokens.hash(challenge); row.bindingHash = binding.bindingHash
            row.purpose = AccountChallengePurpose.passkey.rawValue; row.expiresAt = Date(timeIntervalSince1970: Double(expires)); row.attempts = 0
            row.context = try context.seal(tokens: store.tokens, id: id, userID: userID)
            try await row.create(on: tx)
            return allowed
        }
        let response = Response(status: .ok)
        try response.content.encode(Options(challenge: challenge, rpId: rp, timeout: 300_000, userVerification: "required", allowCredentials: allowed))
        let production = req.application.environment == .production
        response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] =
            AccountCredentialController.Cookie.make(browser.plaintext, expires: Date().addingTimeInterval(300), production: production)
        return response
    }

    func verify(_ req: Request) async throws -> Response {
        do { return try await verifyAssertion(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.reauthentication.failed", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        }
    }

    private func verifyAssertion(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Assertion.self), envelope = try req.content.decode(Envelope.self).credential
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self, from: PasskeyController.decode(envelope.response.clientDataJSON))
        let challenge = try PasskeyController.decode(client.challenge)
        guard challenge.count == 32 else { throw Abort(.badRequest) }
        let userID = try OrgController.actor(req).userID, store = try AccountCredentialController.store(req)
        let production = req.application.environment == .production, (origin, rp) = try PasskeyController().configuration(req, registering: true)
        guard let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string,
              (1...256).contains(browser.utf8.count), let session = req.cookies[SessionCookie.name]?.string else {
            throw AccountCredentialController.problem(.invalidProof, path: req.url.path)
        }
        let claimed: (UUID, Context) = try await req.db.transaction { tx in
            _ = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let row = try await AuthenticationChallenge.query(on: tx).filter(\.$tokenHash == store.tokens.hash(client.challenge)).first(),
                  row.$user.id == userID, row.purpose == AccountChallengePurpose.passkey.rawValue, row.attempts == 0,
                  TokenHasher.constantTimeEquals(row.bindingHash, store.tokens.hash(browser)), let encrypted = row.context, encrypted.count <= 4096 else {
                throw AccountActionProofStore.Failure.invalidProof
            }
            // Read the sealed intent, never a client-supplied replacement action or target.
            let decoded = try JSONDecoder().decode(Context.self, from: store.tokens.openAccountChallenge(encrypted,
                challengeID: row.requireID(), userID: userID, purpose: .passkey))
            let binding = AccountActionBinding(intentID: body.intentID, action: try decoded.intent.action(), sessionHash: store.tokens.hash(session),
                bindingHash: store.tokens.hash(browser), origin: origin, locale: decoded.intent.locale)
            let context = try Context.open(row, tokens: store.tokens, userID: userID, intentID: body.intentID,
                binding: binding, relyingPartyID: rp, challenge: client.challenge, now: Date())
            row.attempts = 1; try await row.update(on: tx)
            return (try row.requireID(), context)
        }
        let manager = try PasskeyController().manager(req, registering: true)
        let completed: Result<String, AccountActionProofStore.Failure> = try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let row = try await AuthenticationChallenge.find(claimed.0, on: tx), row.$user.id == userID,
                  row.purpose == AccountChallengePurpose.passkey.rawValue, row.attempts == 1, row.expiresAt > Date() else {
                return .failure(.invalidProof)
            }
            let credentialID = PasskeyController.base64(try PasskeyController.decode(envelope.id))
            guard let key = try await UserPasskey.query(on: tx).filter(\.$credentialID == credentialID).filter(\.$user.$id == userID)
                .filter(\.$relyingPartyID == rp).first(), let count = UInt32(exactly: key.signCount),
                  try claimed.1.intent.action() != .removePasskey(key.requireID()) else {
                try await row.delete(on: tx)
                try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return .failure(.invalidProof)
            }
            let newCount: Int64
            do {
                if let handle = envelope.response.userHandle {
                    guard try PasskeyController.decode(handle) == Data(userID.uuidString.utf8) else { throw AccountActionProofStore.Failure.invalidProof }
                }
                let verified = try manager.finishAuthentication(credential: body.credential, expectedChallenge: Array(challenge),
                    credentialPublicKey: Array(key.publicKey), credentialCurrentSignCount: count, requireUserVerification: true)
                newCount = Int64(verified.newSignCount)
            } catch {
                try await row.delete(on: tx)
                try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return .failure(.invalidProof)
            }
            let verifiedAt = Date()
            guard row.expiresAt > verifiedAt else { throw AccountActionProofStore.Failure.invalidProof }
            key.signCount = newCount; key.lastUsedAt = verifiedAt; try await key.update(on: tx)
            let binding = AccountActionBinding(intentID: body.intentID, action: try claimed.1.intent.action(), sessionHash: claimed.1.sessionHash,
                bindingHash: claimed.1.bindingHash, origin: origin, locale: claimed.1.intent.locale)
            let source = AccountCredentialSource.passkey(id: try key.requireID(), relyingPartyID: rp,
                revision: AccountActionProofStore.passkeyRevision(key, tokens: store.tokens))
            let proof = try await store.issueVerified(source: source, userID: user.requireID(), binding: binding, verifiedAt: verifiedAt, on: tx)
            try await row.delete(on: tx)
            return .success(proof)
        }
        let proof: String
        do { proof = try completed.get() }
        catch let failure as AccountActionProofStore.Failure { throw AccountCredentialController.problem(failure, path: req.url.path) }
        guard let row = try await AuthenticationChallenge.query(on: req.db).filter(\.$tokenHash == store.tokens.hash(proof)).first() else {
            throw AccountCredentialController.problem(.invalidProof, path: req.url.path)
        }
        let response = Response(status: .ok)
        try response.content.encode(AccountCredentialController.Ready(intentID: body.intentID, expiresAt: row.expiresAt))
        response.cookies[AccountCredentialController.Cookie.proofName(production: production)] =
            AccountCredentialController.Cookie.make(proof, expires: row.expiresAt, production: production)
        response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] =
            AccountCredentialController.Cookie.make(browser, expires: row.expiresAt, production: production)
        return response
    }
}
