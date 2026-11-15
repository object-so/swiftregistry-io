import Fluent
import Foundation
import RegistryCore
import Vapor
import WebAuthn

struct AccountPasskeyRegistrationController: RouteCollection {
    struct Registration: Decodable, Sendable {
        let intentID: UUID
        let name: String
        let credential: RegistrationCredential
    }
    private struct Envelope: Decodable { let credential: PasskeyController.ClientEnvelope }

    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api", "account", "passkeys")
        account.post("options", use: options)
        account.post(use: register)
    }

    func options(_ req: Request) async throws -> Response {
        do { return try await issueOptions(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.passkey.registration.denied", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        }
    }

    private func issueOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(AccountCredentialController.Intent.self)
        guard try intent.action() == .registerPasskey else { throw AccountActionProofStore.Failure.invalidProof }
        let actor = try OrgController.actor(req), store = try AccountCredentialController.store(req)
        let production = req.application.environment == .production
        guard let proof = req.cookies[AccountCredentialController.Cookie.proofName(production: production)]?.string,
              let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string else { throw AccountActionProofStore.Failure.invalidProof }
        let binding = try AccountCredentialController.binding(req, intentID: intent.id, action: .registerPasskey, browserToken: browser, locale: intent.locale)
        let (origin, rp) = try PasskeyController().configuration(req, registering: true)
        let challenge = PasskeyController.base64(TOTP.newSecret())
        let result: ([PasskeyController.RegistrationOptions.Descriptor], Date) = try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(actor.userID, on: tx)
            let checked = try await store.proofContext(token: proof, userID: actor.userID, binding: binding, on: tx, clock: { Date() })
            guard checked.row.expiresAt.timeIntervalSince1970 == Double(checked.context.expiresAt),
                  checked.row.expiresAt > Date(),
                  try await store.sourceIsUsable(checked.context.source, user: user, on: tx, now: Date()),
                  !(try await SSOLoginPolicy.emergencyOwner(actor.userID, on: tx)) else { throw AccountActionProofStore.Failure.invalidProof }
            let keys = try await UserPasskey.query(on: tx).filter(\.$user.$id == actor.userID).filter(\.$relyingPartyID == rp).all()
            let id = UUID()
            var context = AccountPasskeyProofController.Context(version: 1, intent: intent, sessionHash: binding.sessionHash,
                bindingHash: binding.bindingHash, origin: origin, relyingPartyID: rp, challenge: challenge, expiresAt: checked.context.expiresAt)
            context.proofHash = store.tokens.hash(proof)
            let row = AuthenticationChallenge()
            row.id = id; row.$user.id = actor.userID; row.tokenHash = store.tokens.hash(challenge); row.bindingHash = binding.bindingHash
            row.purpose = AccountChallengePurpose.passkeyRegistration.rawValue; row.expiresAt = checked.row.expiresAt; row.attempts = 0
            row.context = try context.seal(tokens: store.tokens, id: id, userID: actor.userID, purpose: .passkeyRegistration)
            try await row.create(on: tx)
            return (keys.map { .init(type: "public-key", id: $0.credentialID) }, checked.row.expiresAt)
        }
        let response = Response(status: .ok)
        try response.content.encode(PasskeyController.RegistrationOptions(challenge: challenge, rp: .init(id: rp, name: "Swift Registry"),
            user: .init(id: PasskeyController.base64(Data(actor.userID.uuidString.utf8)), name: actor.email, displayName: actor.name),
            pubKeyCredParams: [.init(type: "public-key", alg: -7), .init(type: "public-key", alg: -257)],
            timeout: max(1, min(300_000, Int(result.1.timeIntervalSinceNow * 1000))), attestation: "none",
            authenticatorSelection: .init(residentKey: "required", userVerification: "required", requireResidentKey: true),
            excludeCredentials: result.0))
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }

    func register(_ req: Request) async throws -> Response {
        do { return try await finishRegistration(req) }
        catch {
            try await AccountActionProofStore.audit("account.passkey.registration.failed", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            if let failure = error as? AccountActionProofStore.Failure { throw AccountCredentialController.problem(failure, path: req.url.path) }
            throw error
        }
    }

    private func finishRegistration(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Registration.self), envelope = try req.content.decode(Envelope.self).credential
        let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Abort(.unprocessableEntity) }
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self, from: PasskeyController.decode(envelope.response.clientDataJSON))
        let challenge = try PasskeyController.decode(client.challenge)
        let credentialID = PasskeyController.base64(try PasskeyController.decode(envelope.id))
        guard challenge.count == 32, (1...1023).contains(body.credential.rawID.count),
              credentialID == PasskeyController.base64(Data(body.credential.rawID)) else { throw Abort(.badRequest) }
        let userID = try OrgController.actor(req).userID, store = try AccountCredentialController.store(req)
        let production = req.application.environment == .production, (origin, rp) = try PasskeyController().configuration(req, registering: true)
        guard let proof = req.cookies[AccountCredentialController.Cookie.proofName(production: production)]?.string,
              let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string else { throw AccountActionProofStore.Failure.invalidProof }
        let binding = try AccountCredentialController.binding(req, intentID: body.intentID, action: .registerPasskey, browserToken: browser, locale: "ko")
        let claimed: (UUID, AccountPasskeyProofController.Context) = try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let row = try await AuthenticationChallenge.query(on: tx).filter(\.$tokenHash == store.tokens.hash(client.challenge)).first(),
                  row.attempts == 0, row.purpose == AccountChallengePurpose.passkeyRegistration.rawValue else { throw AccountActionProofStore.Failure.invalidProof }
            let context = try AccountPasskeyProofController.Context.open(row, tokens: store.tokens, userID: userID,
                intentID: body.intentID, binding: binding, relyingPartyID: rp, challenge: client.challenge, now: Date(), purpose: .passkeyRegistration)
            guard let expected = context.proofHash, TokenHasher.constantTimeEquals(expected, store.tokens.hash(proof)) else { throw AccountActionProofStore.Failure.invalidProof }
            let checked = try await store.proofContext(token: proof, userID: userID, binding: binding, on: tx, clock: { Date() })
            guard checked.row.expiresAt.timeIntervalSince1970 == Double(context.expiresAt),
                  try await store.sourceIsUsable(checked.context.source, user: user, on: tx, now: Date()),
                  !(try await SSOLoginPolicy.emergencyOwner(userID, on: tx)) else { throw AccountActionProofStore.Failure.invalidProof }
            row.attempts = 1; try await row.update(on: tx)
            return (try row.requireID(), context)
        }
        let verified: WebAuthn.Credential
        do {
            verified = try await PasskeyController().manager(req, registering: true).finishRegistration(challenge: Array(challenge),
                credentialCreationData: body.credential, requireUserVerification: true, confirmCredentialIDNotRegisteredYet: { _ in
                    try await UserPasskey.query(on: req.db).filter(\.$credentialID == credentialID).first() == nil
                })
        } catch {
            try await retire(req, id: claimed.0, userID: userID)
            throw AccountActionProofStore.Failure.invalidProof
        }
        do {
            let response = try await AccountCredentialController().complete(req, intentID: body.intentID, action: .registerPasskey) { user, tx in
                guard let row = try await AuthenticationChallenge.find(claimed.0, on: tx), row.$user.id == userID,
                      row.purpose == AccountChallengePurpose.passkeyRegistration.rawValue, row.attempts == 1,
                      row.expiresAt > Date(), claimed.1.origin == origin, claimed.1.relyingPartyID == rp else { throw AccountActionProofStore.Failure.invalidProof }
                guard try await UserPasskey.query(on: tx).filter(\.$credentialID == credentialID).first() == nil else { throw Abort(.conflict) }
                let key = UserPasskey()
                key.$user.id = try user.requireID(); key.credentialID = credentialID; key.publicKey = Data(verified.publicKey)
                key.relyingPartyID = rp; key.signCount = Int64(verified.signCount); key.name = name; key.createdAt = Date()
                try await key.create(on: tx)
            }
            response.status = .created
            await AccountController.securityNotice(req)
            return response
        } catch {
            try await retire(req, id: claimed.0, userID: userID)
            throw error
        }
    }

    private func retire(_ req: Request, id: UUID, userID: UUID) async throws {
        try await req.db.transaction { tx in
            _ = try await AccountSecurityStore.lockUser(userID, on: tx)
            if let row = try await AuthenticationChallenge.find(id, on: tx), row.$user.id == userID,
               row.purpose == AccountChallengePurpose.passkeyRegistration.rawValue { try await row.delete(on: tx) }
        }
    }
}
