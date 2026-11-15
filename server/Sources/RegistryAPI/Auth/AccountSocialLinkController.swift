import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct AccountSocialLinkController: RouteCollection {
    enum Failure: Error { case conflict }
    enum Outcome: String {
        case linked, canceled, conflict, failed
        case reauthenticationRequired = "reauthentication-required"
    }

    func boot(routes: any RoutesBuilder) throws {
        routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api", "account", "connections")
            .post(":provider", "start", use: start)
    }

    static func conflict(_ path: String) -> RegistryAbort {
        RegistryAbort(RegistryProblem(type: "https://swiftregistry.io/problems/account-connection-conflict",
            title: "This sign-in connection is already in use", status: 409, instance: path))
    }

    func start(_ req: Request) async throws -> Response {
        do { return try await startAuthorization(req) }
        catch let failure as AccountActionProofStore.Failure {
            try await AccountActionProofStore.audit("account.identity.link.denied", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw AccountCredentialController.problem(failure, path: req.url.path)
        } catch is Failure {
            try await AccountActionProofStore.audit("account.identity.link.conflict", userID: OrgController.actor(req).userID, denied: true, on: req.db)
            throw Self.conflict(req.url.path)
        }
    }

    private func startAuthorization(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(AccountCredentialController.Intent.self)
        guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
              try intent.action() == .link(provider), let client = req.application.socialLoginClients[provider] else {
            throw AccountActionProofStore.Failure.invalidProof
        }
        let store = try AccountCredentialController.store(req), userID = try OrgController.actor(req).userID
        let production = req.application.environment == .production
        guard let proof = req.cookies[AccountCredentialController.Cookie.proofName(production: production)]?.string,
              let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string else {
            throw AccountActionProofStore.Failure.invalidProof
        }
        let binding = try AccountCredentialController.binding(req, intentID: intent.id, action: .link(provider), browserToken: browser, locale: intent.locale)
        let state = store.tokens.generate(), verifier = store.tokens.generate().plaintext, nonce = store.tokens.generate().plaintext
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            let checked = try await store.proofContext(token: proof, userID: userID, binding: binding, on: tx, clock: req.application.socialLoginClock)
            guard checked.row.expiresAt.timeIntervalSince1970 == Double(checked.context.expiresAt),
                  checked.row.expiresAt > req.application.socialLoginClock(),
                  try await store.sourceIsUsable(checked.context.source, user: user, on: tx, now: req.application.socialLoginClock()),
                  !(try await SSOLoginPolicy.emergencyOwner(userID, on: tx)) else { throw AccountActionProofStore.Failure.invalidProof }
            guard try await SocialIdentity.query(on: tx).filter(\.$user.$id == userID).filter(\.$provider == provider).first() == nil else {
                throw Failure.conflict
            }
            let id = UUID()
            var context = AccountSocialProofContext(version: 1, intent: intent, provider: provider, revision: client.revision,
                origin: binding.origin, sessionHash: binding.sessionHash, bindingHash: binding.bindingHash,
                issuedAt: checked.context.issuedAt, expiresAt: checked.context.expiresAt,
                payload: .authorization(verifier: verifier, nonce: nonce))
            context.proofHash = store.tokens.hash(proof)
            let row = AuthenticationChallenge()
            row.id = id; row.$user.id = userID; row.tokenHash = state.hash; row.bindingHash = binding.bindingHash
            row.purpose = AccountChallengePurpose.socialLink.rawValue; row.expiresAt = checked.row.expiresAt; row.attempts = 0
            row.context = try context.seal(tokens: store.tokens, id: id, userID: userID, now: req.application.socialLoginClock(), purpose: .socialLink)
            try await row.create(on: tx)
        }
        let response = Response(status: .ok)
        try response.content.encode(SocialLoginController.Authorization(authorizationURL: SocialIdentityProofVerifier.authorizationURL(
            client: client, origin: binding.origin, state: state.plaintext, verifier: verifier, nonce: nonce)))
        return response
    }

    static func destination(origin: String, locale: String, intentID: UUID?, outcome: Outcome) -> String {
        var url = URLComponents(string: origin)!
        url.path = "/\(locale)/account"
        url.queryItems = [URLQueryItem(name: "connection", value: outcome.rawValue)]
        if let intentID { url.queryItems?.append(URLQueryItem(name: "intent", value: intentID.uuidString)) }
        return url.string!
    }

    private func redirect(_ req: Request, origin: String, locale: String, intentID: UUID?, outcome: Outcome) -> Response {
        let response = req.redirect(to: Self.destination(origin: origin, locale: locale, intentID: intentID, outcome: outcome), redirectType: .normal)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }

    func callbackIfPresent(_ req: Request) async throws -> Response? {
        guard let tokens = req.application.tokenHasher else { return nil }
        let items = URLComponents(string: req.url.string)?.queryItems ?? []
        func single(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard let state = single("state"), (1...256).contains(state.utf8.count),
              let candidate = try await AuthenticationChallenge.query(on: req.db).filter(\.$tokenHash == tokens.hash(state))
                .filter(\.$purpose == AccountChallengePurpose.socialLink.rawValue).first() else { return nil }
        let (origin, _) = try PasskeyController().configuration(req, registering: true)
        let preferred = req.headers.first(name: .acceptLanguage)?.prefix(2).lowercased() ?? "ko"
        var locale = ["ko", "en", "ja"].contains(preferred) ? preferred : "ko", intentID: UUID?
        var claimed: UUID?, owner: UUID?
        do {
            let production = req.application.environment == .production
            guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
                  let client = req.application.socialLoginClients[provider], let session = req.cookies[SessionCookie.name]?.string,
                  (1...256).contains(session.utf8.count),
                  let actor = try await req.sessionStore?.resolveActor(tokenHash: tokens.hash(session), now: req.application.socialLoginClock()),
                  candidate.$user.id == actor.userID,
                  let proof = req.cookies[AccountCredentialController.Cookie.proofName(production: production)]?.string,
                  (1...256).contains(proof.utf8.count),
                  let browser = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string,
                  (1...256).contains(browser.utf8.count) else { throw AccountActionProofStore.Failure.invalidProof }
            owner = actor.userID; req.authenticatedActor = actor
            let code = single("code"), error = single("error")
            guard items.filter({ $0.name == "code" }).count <= 1, items.filter({ $0.name == "error" }).count <= 1,
                  (code == nil) != (error == nil), code != "", error != "", (code?.utf8.count ?? 0) <= 8192,
                  (error?.utf8.count ?? 0) <= 256 else { throw AccountActionProofStore.Failure.invalidProof }
            let context = try await req.db.transaction { tx in
                let user = try await AccountSecurityStore.lockUser(actor.userID, on: tx)
                guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.attempts == 0,
                      let encrypted = row.context, encrypted.count <= 4096 else { throw AccountActionProofStore.Failure.invalidProof }
                let decoded = try JSONDecoder().decode(AccountSocialProofContext.self, from: tokens.openAccountChallenge(encrypted,
                    challengeID: row.requireID(), userID: actor.userID, purpose: .socialLink))
                let binding = try AccountCredentialController.binding(req, intentID: decoded.intent.id, action: .link(provider), browserToken: browser, locale: decoded.intent.locale)
                let value = try AccountSocialProofContext.open(row, tokens: tokens, userID: actor.userID, provider: provider,
                    revision: client.revision, binding: binding, now: req.application.socialLoginClock(), purpose: .socialLink)
                guard let expected = value.proofHash, TokenHasher.constantTimeEquals(expected, tokens.hash(proof)) else { throw AccountActionProofStore.Failure.invalidProof }
                let store = try AccountCredentialController.store(req)
                let checked = try await store.proofContext(token: proof, userID: actor.userID, binding: binding, on: tx, clock: req.application.socialLoginClock)
                guard checked.row.expiresAt.timeIntervalSince1970 == Double(value.expiresAt),
                      try await store.sourceIsUsable(checked.context.source, user: user, on: tx, now: req.application.socialLoginClock()) else { throw AccountActionProofStore.Failure.invalidProof }
                row.attempts = 1; try await row.update(on: tx)
                return value
            }
            claimed = try candidate.requireID(); locale = context.intent.locale; intentID = context.intent.id
            if let error {
                let outcome: Outcome = error == "access_denied" ? .canceled : .failed
                try await retire(req, id: candidate.requireID(), userID: actor.userID, outcome: outcome)
                return redirect(req, origin: origin, locale: locale, intentID: intentID, outcome: outcome)
            }
            guard case let .authorization(verifier, nonce) = context.payload, let code else { throw AccountActionProofStore.Failure.invalidProof }
            let identity = try await SocialIdentityProofVerifier.verify(req, client: client, code: code, origin: origin, verifier: verifier, nonce: nonce)
            let store = try AccountCredentialController.store(req)
            let binding = try AccountCredentialController.binding(req, intentID: context.intent.id, action: .link(provider), browserToken: browser, locale: context.intent.locale)
            let generated = tokens.generate()
            let completed = try await store.withProof(token: proof, userID: actor.userID, binding: binding,
                newSessionHash: generated.hash, clock: req.application.socialLoginClock) { user, tx in
                guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.$user.id == actor.userID,
                      row.purpose == AccountChallengePurpose.socialLink.rawValue, row.attempts == 1,
                      row.expiresAt > req.application.socialLoginClock(),
                      req.application.socialLoginClients[provider]?.revision == context.revision else { throw AccountActionProofStore.Failure.invalidProof }
                guard try await SocialIdentity.query(on: tx).filter(\.$user.$id == user.requireID()).filter(\.$provider == provider).first() == nil else {
                    throw Failure.conflict
                }
                guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
                let id = UUID()
                let inserted = try await sql.raw("""
                    INSERT INTO social_identities (id, user_id, provider, issuer, subject, created_at)
                    VALUES (\(bind: id), \(bind: user.requireID()), \(bind: provider.rawValue), \(bind: provider.issuer), \(bind: identity.sub), \(bind: req.application.socialLoginClock()))
                    ON CONFLICT (provider, issuer, subject) DO NOTHING RETURNING id
                    """).all()
                guard !inserted.isEmpty else { throw Failure.conflict }
                guard row.expiresAt > req.application.socialLoginClock(),
                      req.application.socialLoginClients[provider]?.revision == context.revision else { throw AccountActionProofStore.Failure.invalidProof }
                return id
            }
            let response = try AuthController.sessionResponse(req, actor: completed.actor, token: generated.plaintext,
                expires: req.application.socialLoginClock().addingTimeInterval(SessionCookie.ttl))
            response.status = .seeOther; response.body = .empty
            response.headers.replaceOrAdd(name: .location, value: Self.destination(origin: origin, locale: locale, intentID: intentID, outcome: .linked))
            response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
            response.cookies[AccountCredentialController.Cookie.proofName(production: production)] = AccountCredentialController.Cookie.clear(production: production)
            response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] = AccountCredentialController.Cookie.clear(production: production)
            return response
        } catch {
            let outcome: Outcome = error is Failure ? .conflict : (error is AccountActionProofStore.Failure ? .reauthenticationRequired : .failed)
            if let claimed, let owner { try await retire(req, id: claimed, userID: owner, outcome: outcome) }
            else if let owner { try await AccountActionProofStore.audit("account.identity.link.denied", userID: owner, denied: true, on: req.db) }
            return redirect(req, origin: origin, locale: locale, intentID: intentID, outcome: outcome)
        }
    }

    private func retire(_ req: Request, id: UUID, userID: UUID, outcome: Outcome) async throws {
        try await req.db.transaction { tx in
            _ = try await AccountSecurityStore.lockUser(userID, on: tx)
            if let row = try await AuthenticationChallenge.find(id, on: tx), row.$user.id == userID,
               row.purpose == AccountChallengePurpose.socialLink.rawValue { try await row.delete(on: tx) }
            let action = outcome == .conflict ? "account.identity.link.conflict" : (outcome == .canceled ? "account.identity.link.canceled" : "account.identity.link.failed")
            try await AccountActionProofStore.audit(action, userID: userID, denied: true, on: tx)
        }
    }
}
