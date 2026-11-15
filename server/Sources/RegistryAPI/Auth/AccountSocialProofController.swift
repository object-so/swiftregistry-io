import Fluent
import Foundation
import RegistryCore
import Vapor

struct AccountSocialProofController: RouteCollection {
    struct MFA: Content, CustomStringConvertible, CustomDebugStringConvertible {
        let intentID: UUID
        let code: String?
        let recoveryCode: String?
        var description: String { "AccountSocialProofController.MFA([REDACTED])" }
        var debugDescription: String { description }
    }
    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api", "account", "reauth")
        account.post("social", ":provider", use: start)
        account.post("mfa", use: mfa)
    }

    func start(_ req: Request) async throws -> Response {
        do { return try await startAuthorization(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.reauthentication.failed", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        }
    }

    private func startAuthorization(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(AccountCredentialController.Intent.self), action = try intent.action()
        guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
              let client = req.application.socialLoginClients[provider] else { throw AccountCredentialController.problem(.invalidProof, path: req.url.path) }
        let store = try AccountCredentialController.store(req), userID = try OrgController.actor(req).userID
        let browser = store.tokens.generate(), state = store.tokens.generate(), verifier = store.tokens.generate().plaintext, nonce = store.tokens.generate().plaintext
        let binding = try AccountCredentialController.binding(req, intentID: intent.id, action: action, browserToken: browser.plaintext, locale: intent.locale)
        let now = req.application.socialLoginClock()
        guard now.timeIntervalSince1970.isFinite, (0...253_402_300_499).contains(now.timeIntervalSince1970) else { throw AccountActionProofStore.Failure.invalidProof }
        let issued = Int64(now.timeIntervalSince1970.rounded(.down)), id = UUID()
        let context = AccountSocialProofContext(version: 1, intent: intent, provider: provider, revision: client.revision,
            origin: binding.origin, sessionHash: binding.sessionHash, bindingHash: binding.bindingHash,
            issuedAt: issued, expiresAt: issued + 300, payload: .authorization(verifier: verifier, nonce: nonce))
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            let identities = try await SocialIdentity.query(on: tx).filter(\.$user.$id == userID).filter(\.$provider == provider).all()
            var usable = false
            for identity in identities {
                let source = AccountCredentialSource.social(id: try identity.requireID(), provider: provider,
                    revision: AccountActionProofStore.socialRevision(identity, tokens: store.tokens), configurationRevision: client.revision)
                if try await store.sourceIsUsable(source, user: user, on: tx, now: now) { usable = true; break }
            }
            guard usable else { throw AccountActionProofStore.Failure.invalidProof }
            let row = AuthenticationChallenge()
            row.id = id; row.$user.id = userID; row.tokenHash = state.hash; row.bindingHash = binding.bindingHash
            row.purpose = AccountChallengePurpose.socialReauthentication.rawValue; row.attempts = 0
            row.expiresAt = Date(timeIntervalSince1970: Double(context.expiresAt))
            row.context = try context.seal(tokens: store.tokens, id: id, userID: userID, now: now)
            try await row.create(on: tx)
        }
        var url = URLComponents(string: provider.authorizationEndpoint)!
        url.queryItems = ["response_type": "code", "client_id": client.clientID,
            "redirect_uri": binding.origin + "/api/auth/social/\(provider.rawValue)/callback", "scope": provider.scope,
            "state": state.plaintext, "nonce": nonce, "code_challenge": OIDCIdentity.challenge(verifier),
            "code_challenge_method": "S256", "prompt": "select_account"].map { URLQueryItem(name: $0.key, value: $0.value) }
        let response = Response(status: .ok), production = req.application.environment == .production
        try response.content.encode(SocialLoginController.Authorization(authorizationURL: url.string!))
        response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] =
            AccountCredentialController.Cookie.make(browser.plaintext, expires: Date(timeIntervalSince1970: Double(context.expiresAt)), production: production, now: now)
        return response
    }

    static func returnToAccount(_ req: Request, origin: String, locale: String, intentID: UUID?, result: String) -> Response {
        var url = URLComponents(string: origin)!
        url.path = "/\(locale)/account"; url.queryItems = [URLQueryItem(name: "reauth", value: result)]
        if let intentID { url.queryItems?.append(URLQueryItem(name: "intent", value: intentID.uuidString)) }
        let response = req.redirect(to: url.string!, redirectType: .normal)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }

    /// The shared OAuth callback dispatches here only when state belongs to an account-purpose row.
    func callbackIfPresent(_ req: Request) async throws -> Response? {
        guard let tokens = req.application.tokenHasher else { return nil }
        let items = URLComponents(string: req.url.string)?.queryItems ?? []
        let states = items.filter { $0.name == "state" }
        guard states.count == 1, let state = states.first?.value, (1...256).contains(state.utf8.count) else { return nil }
        guard let candidate = try await AuthenticationChallenge.query(on: req.db).filter(\.$tokenHash == tokens.hash(state))
            .filter(\.$purpose == AccountChallengePurpose.socialReauthentication.rawValue).first() else { return nil }
        let (origin, _) = try PasskeyController().configuration(req, registering: true)
        let preferred = req.headers.first(name: .acceptLanguage)?.prefix(2).lowercased() ?? "ko"
        var locale = ["ko", "en", "ja"].contains(preferred) ? preferred : "ko", intentID: UUID?
        var claimed: UUID?, owner: UUID?
        do {
            guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
                  let client = req.application.socialLoginClients[provider], let session = req.cookies[SessionCookie.name]?.string,
                  (1...256).contains(session.utf8.count),
                  let actor = try await req.sessionStore?.resolveActor(tokenHash: tokens.hash(session), now: req.application.socialLoginClock()),
                  candidate.$user.id == actor.userID else { throw AccountActionProofStore.Failure.invalidProof }
            req.authenticatedActor = actor; owner = actor.userID
            let production = req.application.environment == .production
            guard let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string,
                  (1...256).contains(browser.utf8.count) else { throw AccountActionProofStore.Failure.invalidProof }
            func single(_ name: String) -> String? {
                let values = items.filter { $0.name == name }; return values.count == 1 ? values.first?.value : nil
            }
            let code = single("code"), error = single("error")
            guard items.filter({ $0.name == "code" }).count <= 1, items.filter({ $0.name == "error" }).count <= 1,
                  (code == nil) != (error == nil), code != "", error != "", (code?.utf8.count ?? 0) <= 8192,
                  (error?.utf8.count ?? 0) <= 256 else { throw AccountActionProofStore.Failure.invalidProof }
            let context: AccountSocialProofContext = try await req.db.transaction { tx in
                _ = try await AccountSecurityStore.lockUser(actor.userID, on: tx)
                guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.attempts == 0,
                      let encrypted = row.context, encrypted.count <= 4096 else { throw AccountActionProofStore.Failure.invalidProof }
                let decoded = try JSONDecoder().decode(AccountSocialProofContext.self, from: tokens.openAccountChallenge(encrypted,
                    challengeID: row.requireID(), userID: actor.userID, purpose: .socialReauthentication))
                let binding = try AccountCredentialController.binding(req, intentID: decoded.intent.id, action: decoded.intent.action(), browserToken: browser, locale: decoded.intent.locale)
                let value = try AccountSocialProofContext.open(row, tokens: tokens, userID: actor.userID, provider: provider,
                    revision: client.revision, binding: binding, now: req.application.socialLoginClock())
                guard case .authorization = value.payload else { throw AccountActionProofStore.Failure.invalidProof }
                row.attempts = 1; try await row.update(on: tx)
                return value
            }
            claimed = try candidate.requireID(); locale = context.intent.locale; intentID = context.intent.id
            if let error {
                try await retire(req, id: candidate.requireID(), userID: actor.userID)
                return Self.returnToAccount(req, origin: origin, locale: locale, intentID: intentID, result: error == "access_denied" ? "canceled" : "failed")
            }
            guard case let .authorization(verifier, nonce) = context.payload, let code else { throw AccountActionProofStore.Failure.invalidProof }
            let identity = try await SocialIdentityProofVerifier.verify(req, client: client, code: code, origin: origin, verifier: verifier, nonce: nonce)
            let verifiedAt = req.application.socialLoginClock()
            guard verifiedAt.timeIntervalSince1970.isFinite,
                  (0...253_402_300_499).contains(verifiedAt.timeIntervalSince1970) else { throw AccountActionProofStore.Failure.invalidProof }
            let proof: String? = try await req.db.transaction { tx in
                let user = try await AccountSecurityStore.lockUser(actor.userID, on: tx)
                guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.attempts == 1,
                      row.expiresAt > req.application.socialLoginClock(), req.application.socialLoginClients[provider]?.revision == client.revision,
                      let linked = try await SocialIdentity.query(on: tx).filter(\.$user.$id == actor.userID).filter(\.$provider == provider)
                        .filter(\.$issuer == provider.issuer).filter(\.$subject == identity.sub).first() else { throw AccountActionProofStore.Failure.invalidProof }
                let store = try AccountCredentialController.store(req)
                let source = AccountCredentialSource.social(id: try linked.requireID(), provider: provider,
                    revision: AccountActionProofStore.socialRevision(linked, tokens: tokens), configurationRevision: client.revision)
                guard try await store.sourceIsUsable(source, user: user, on: tx, now: req.application.socialLoginClock()) else { throw AccountActionProofStore.Failure.invalidProof }
                if try await UserTOTP.query(on: tx).filter(\.$user.$id == actor.userID).filter(\.$confirmedAt != nil).first() != nil {
                    let pending = AccountSocialProofContext(version: 1, intent: context.intent, provider: provider, revision: client.revision,
                        origin: context.origin, sessionHash: context.sessionHash, bindingHash: context.bindingHash, issuedAt: context.issuedAt,
                        expiresAt: context.expiresAt, payload: .mfa(source: source, verifiedAt: Int64(verifiedAt.timeIntervalSince1970.rounded(.down))))
                    row.context = try pending.seal(tokens: tokens, id: row.requireID(), userID: actor.userID, now: req.application.socialLoginClock())
                    row.attempts = 2; try await row.update(on: tx)
                    return nil
                }
                let binding = try AccountCredentialController.binding(req, intentID: context.intent.id, action: context.intent.action(), browserToken: browser, locale: context.intent.locale)
                let proof = try await store.issueVerified(source: source, userID: actor.userID, binding: binding, verifiedAt: verifiedAt,
                    on: tx, clock: req.application.socialLoginClock)
                try await row.delete(on: tx)
                return proof
            }
            let response = Self.returnToAccount(req, origin: origin, locale: locale, intentID: intentID, result: proof == nil ? "mfa" : "ready")
            if let proof { try await setProof(req, response: response, proof: proof, userID: actor.userID, browser: browser) }
            return response
        } catch {
            if let claimed, let owner { try await retire(req, id: claimed, userID: owner) }
            else if let owner { try await AccountActionProofStore.audit("account.reauthentication.failed", userID: owner, denied: true, on: req.db) }
            return Self.returnToAccount(req, origin: origin, locale: locale, intentID: intentID, result: "failed")
        }
    }

    private func retire(_ req: Request, id: UUID, userID: UUID) async throws {
        try await req.db.transaction { tx in
            _ = try await AccountSecurityStore.lockUser(userID, on: tx)
            if let row = try await AuthenticationChallenge.find(id, on: tx), row.$user.id == userID,
               row.purpose == AccountChallengePurpose.socialReauthentication.rawValue { try await row.delete(on: tx) }
            try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
        }
    }

    private func setProof(_ req: Request, response: Response, proof: String, userID: UUID, browser: String) async throws {
        guard let tokens = req.application.tokenHasher,
              let row = try await AuthenticationChallenge.query(on: req.db).filter(\.$user.$id == userID).filter(\.$tokenHash == tokens.hash(proof)).first(),
              row.expiresAt > req.application.socialLoginClock() else { throw AccountActionProofStore.Failure.invalidProof }
        let production = req.application.environment == .production
        response.cookies[AccountCredentialController.Cookie.proofName(production: production)] =
            AccountCredentialController.Cookie.make(proof, expires: row.expiresAt, production: production, now: req.application.socialLoginClock())
        response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] =
            AccountCredentialController.Cookie.make(browser, expires: row.expiresAt, production: production, now: req.application.socialLoginClock())
    }

    func mfa(_ req: Request) async throws -> Response {
        do { return try await finishMFA(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.reauthentication.failed", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        }
    }

    private func finishMFA(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(MFA.self), userID = try OrgController.actor(req).userID, store = try AccountCredentialController.store(req)
        guard (body.code?.utf8.count ?? 0) <= 64, (body.recoveryCode?.utf8.count ?? 0) <= 256,
              let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: req.application.environment == .production)]?.string,
              (1...256).contains(browser.utf8.count) else { throw AccountCredentialController.problem(.invalidProof, path: req.url.path) }
        let proof: String? = try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let row = try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID)
                .filter(\.$purpose == AccountChallengePurpose.socialReauthentication.rawValue).filter(\.$attempts == 2)
                .filter(\.$bindingHash == store.tokens.hash(browser)).first(), let encrypted = row.context, encrypted.count <= 4096 else {
                try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return nil
            }
            let decoded = try JSONDecoder().decode(AccountSocialProofContext.self, from: store.tokens.openAccountChallenge(encrypted,
                challengeID: row.requireID(), userID: userID, purpose: .socialReauthentication))
            guard let client = req.application.socialLoginClients[decoded.provider] else {
                try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return nil
            }
            let binding = try AccountCredentialController.binding(req, intentID: body.intentID, action: decoded.intent.action(), browserToken: browser, locale: decoded.intent.locale)
            let context = try AccountSocialProofContext.open(row, tokens: store.tokens, userID: userID, provider: decoded.provider,
                revision: client.revision, binding: binding, now: req.application.socialLoginClock())
            guard case let .mfa(source, verifiedAt) = context.payload,
                  try await store.sourceIsUsable(source, user: user, on: tx, now: req.application.socialLoginClock()),
                  try await AccountSecurityStore(database: tx, tokens: store.tokens).verifyMFA(userID: userID,
                    code: body.code, recoveryCode: body.recoveryCode, on: tx, now: req.application.socialLoginClock()) else {
                try await AccountActionProofStore.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return nil
            }
            let proof = try await store.issueVerified(source: source, userID: userID, binding: binding,
                verifiedAt: Date(timeIntervalSince1970: Double(verifiedAt)), on: tx, clock: req.application.socialLoginClock)
            try await row.delete(on: tx)
            return proof
        }
        guard let proof else { throw AccountCredentialController.problem(.invalidProof, path: req.url.path) }
        let response = Response(status: .ok)
        try await setProof(req, response: response, proof: proof, userID: userID, browser: browser)
        let row = try await AuthenticationChallenge.query(on: req.db).filter(\.$tokenHash == store.tokens.hash(proof)).first()
        guard let row else { throw AccountCredentialController.problem(.invalidProof, path: req.url.path) }
        try response.content.encode(AccountCredentialController.Ready(intentID: body.intentID, expiresAt: row.expiresAt))
        return response
    }
}
