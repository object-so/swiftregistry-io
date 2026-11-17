import Fluent
import Foundation
import RegistryCore
import Vapor

/// Registered with the account callers; these attempts never enter login/JIT completion.
struct AccountSSOProofController: RouteCollection {
    struct Start: Content { let intentID: UUID; let expiresAt: Date; let protocolKind: AccountSSOProofContext.ProtocolKind; let authorizationURL: String }
    private struct Claim: Sendable {
        let row: AuthenticationChallenge
        let context: AccountSSOProofContext
        let userID: UUID
        let browser: String
        let purpose: AccountChallengePurpose
    }
    private struct SAMLForm: Decodable { let SAMLResponse: String; let RelayState: String }

    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard(), AccountContextGuard(), DashboardCSRFGuard()).grouped("api", "account", "reauth", "sso")
        account.on(.POST, ":identityID", body: .collect(maxSize: "4kb"), use: start)
        account.get("saml", "complete", use: completeSAML)
    }

    private static func denied(_ req: Request) -> RegistryAbort { AccountCredentialController.problem(.invalidProof, path: req.url.path) }
    private static func pendingName(_ production: Bool) -> String { production ? "__Host-swr_account_sso_result" : "swr_account_sso_result" }
    private func browser(_ req: Request) throws -> String {
        let production = req.application.environment == .production
        guard let value = req.cookies[AccountCredentialController.Cookie.bindingName(production: production)]?.string,
              (1...256).contains(value.utf8.count) else { throw Self.denied(req) }
        return value
    }
    private func sessionHash(_ req: Request, tokens: TokenHasher) throws -> String {
        guard let value = req.cookies[SessionCookie.name]?.string, (1...256).contains(value.utf8.count) else { throw Self.denied(req) }
        return tokens.hash(value)
    }
    private func origin(_ req: Request) throws -> String { try PasskeyController().configuration(req, registering: true).0 }
    private func displayHint(_ req: Request, row: AuthenticationChallenge, purpose: AccountChallengePurpose, origin: String) -> (locale: String, intentID: UUID?) {
        let preferred = req.headers.first(name: .acceptLanguage)?.prefix(2).lowercased() ?? "ko"
        let fallback = ["ko", "en", "ja"].contains(preferred) ? preferred : "ko"
        guard let tokens = req.application.tokenHasher, let userID = row.$user.id, let encrypted = row.context, encrypted.count <= 4096,
              let browser = try? browser(req), let id = row.id,
              let bytes = try? tokens.openAccountChallenge(encrypted, challengeID: id, userID: userID, purpose: purpose),
              let value = try? JSONDecoder().decode(AccountSSOProofContext.self, from: bytes), value.version == 1,
              ["ko", "en", "ja"].contains(value.intent.locale), value.matchesBrowser(origin: origin, bindingHash: tokens.hash(browser)) else { return (fallback, nil) }
        // Authenticated display metadata may survive expiry; it never authorizes a claim or mutation.
        return (value.intent.locale, value.intent.id)
    }

    func start(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(AccountCredentialController.Intent.self); _ = try intent.action()
        guard let raw = req.parameters.get("identityID"), let id = UUID(uuidString: raw) else { throw Self.denied(req) }
        let userID = try OrgController.actor(req).userID, store = try AccountCredentialController.store(req)
        let db = try BillingController.database(req), clock = req.application.socialLoginClock
        guard let identity = try await SSOIdentity.find(id, on: db), identity.$user.id == userID,
              let config = try await OrganizationSSO.query(on: db).filter(\.$organization.$id == identity.$organization.id).first(),
              let kind = AccountSSOProofContext.ProtocolKind(rawValue: config.protocolName) else { throw Self.denied(req) }
        let source = AccountCredentialSource.sso(id: id, organizationID: identity.$organization.id,
            revision: AccountActionProofStore.ssoRevision(identity, tokens: store.tokens), configurationRevision: config.revision)
        guard let user = try await User.find(userID, on: db), try await store.sourceIsUsable(source, user: user, on: db, now: clock()) else { throw Self.denied(req) }
        let state = store.tokens.generate(), binding = store.tokens.generate(), start = clock()
        guard start.timeIntervalSince1970.isFinite, (0...253_402_300_499).contains(start.timeIntervalSince1970) else { throw Self.denied(req) }
        let issued = Int64(start.timeIntervalSince1970.rounded(.down)), origin = try self.origin(req)
        let nonce = kind == .saml ? "_" + UUID().uuidString : store.tokens.generate().plaintext
        let verifier = kind == .oidc ? store.tokens.generate().plaintext : nil
        let context = AccountSSOProofContext(version: 1, intent: intent, source: source, protocolKind: kind,
            origin: origin, sessionHash: try sessionHash(req, tokens: store.tokens), bindingHash: binding.hash,
            issuedAt: issued, expiresAt: issued + 300, payload: .authorization(verifier: verifier, nonce: nonce))
        let authorizationURL: String
        if kind == .oidc {
            let doc = try await SSOController().discovery(config, req: req)
            guard let verifier, var url = URLComponents(string: doc.authorization_endpoint) else { throw Self.denied(req) }
            let reserved = Set(["response_type", "client_id", "redirect_uri", "scope", "state", "nonce", "code_challenge", "code_challenge_method", "max_age", "prompt"])
            guard !(url.queryItems ?? []).contains(where: { reserved.contains($0.name) }) else { throw Self.denied(req) }
            let parameters = ["response_type": "code", "client_id": config.clientID, "redirect_uri": try SSOController().redirectURI(req),
                "scope": "openid email", "state": state.plaintext, "nonce": nonce, "code_challenge": OIDCIdentity.challenge(verifier),
                "code_challenge_method": "S256", "max_age": "0", "prompt": "login"]
            url.queryItems = (url.queryItems ?? []) + parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let value = url.string else { throw Self.denied(req) }; authorizationURL = value
        } else {
            guard let pem = config.idpCertificatePEM else { throw Self.denied(req) }
            _ = try SAMLIdentity.pinnedKey(pem, now: clock())
            authorizationURL = try SSOController().samlAuthorizationURL(config, req: req, requestID: nonce, state: state.plaintext,
                urls: SSOController().samlURLs(req), forceAuthn: true, now: clock())
        }
        guard authorizationURL.utf8.count <= 8192 else { throw Self.denied(req) }
        try await db.transaction { tx in
            let current = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard try await store.currentSessionExpiry(userID: userID, hash: context.sessionHash, on: tx, clock: clock) != nil,
                  try await store.sourceIsUsable(source, user: current, on: tx, now: clock()) else { throw Self.denied(req) }
            let row = AuthenticationChallenge(); row.id = UUID(); row.$user.id = userID
            row.tokenHash = state.hash; row.bindingHash = binding.hash; row.purpose = AccountChallengePurpose.ssoReauthentication.rawValue
            row.passwordHash = nil; row.expiresAt = Date(timeIntervalSince1970: Double(context.expiresAt)); row.attempts = 0
            row.context = try context.seal(tokens: store.tokens, id: row.requireID(), userID: userID, purpose: .ssoReauthentication, now: clock())
            try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).filter(\.$expiresAt < clock()).delete()
            try await row.create(on: tx)
            try await AccountActionProofStore.audit("account.sso.reauthentication.started", userID: userID, on: tx)
        }
        let response = Response(status: .ok)
        try response.content.encode(Start(intentID: intent.id, expiresAt: Date(timeIntervalSince1970: Double(context.expiresAt)), protocolKind: kind, authorizationURL: authorizationURL))
        let production = req.application.environment == .production
        var cookie = AccountCredentialController.Cookie.make(binding.plaintext, expires: Date(timeIntervalSince1970: Double(context.expiresAt)), production: production, now: clock())
        if kind == .saml { cookie.isSecure = true; cookie.sameSite = .some(.none) }
        response.cookies[AccountCredentialController.Cookie.bindingName(production: production)] = cookie
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }

    private func claim(_ req: Request, candidate: AuthenticationChallenge, kind: AccountSSOProofContext.ProtocolKind) async throws -> Claim {
        guard let userID = candidate.$user.id else { throw Self.denied(req) }
        let store = try AccountCredentialController.store(req), browser = try self.browser(req), origin = try self.origin(req), clock = req.application.socialLoginClock
        let result: Result<Claim, AccountActionProofStore.Failure> = try await BillingController.database(req).transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.attempts == 0,
                  row.tokenHash == candidate.tokenHash, row.$user.id == userID else { throw Self.denied(req) }
            let context = try AccountSSOProofContext.open(row, tokens: store.tokens, purpose: .ssoReauthentication, now: clock())
            guard context.protocolKind == kind, case .authorization = context.payload,
                  context.matchesBrowser(origin: origin, bindingHash: store.tokens.hash(browser)),
                  try await store.currentSessionExpiry(userID: userID, hash: context.sessionHash, on: tx, clock: clock) != nil else { throw Self.denied(req) }
            if kind == .oidc { _ = try context.actionBinding(sessionHash: sessionHash(req, tokens: store.tokens), bindingHash: store.tokens.hash(browser), origin: origin) }
            guard try await store.sourceIsUsable(context.source, user: user, on: tx, now: clock()) else {
                try await row.delete(on: tx)
                try await AccountActionProofStore.audit("account.sso.reauthentication.failed", userID: userID, denied: true, on: tx)
                return .failure(.invalidProof)
            }
            row.attempts = 1; try await row.update(on: tx)
            return .success(Claim(row: row, context: context, userID: userID, browser: browser, purpose: .ssoReauthentication))
        }
        return try result.get()
    }

    private func config(_ req: Request, claim: Claim) async throws -> OrganizationSSO {
        guard case let .sso(id, org, _, revision) = claim.context.source,
              let identity = try await SSOIdentity.find(id, on: BillingController.database(req)),
              identity.$user.id == claim.userID, identity.$organization.id == org,
              let config = try await OrganizationSSO.query(on: BillingController.database(req)).filter(\.$organization.$id == org).first(),
              config.enabled, config.revision == revision, config.protocolName == claim.context.protocolKind.rawValue,
              TokenHasher.constantTimeEquals(identity.issuer, config.issuer) else { throw Self.denied(req) }
        return config
    }

    private func verifySubject(_ req: Request, claim: Claim, subject: String) async throws {
        guard case let .sso(id, _, _, _) = claim.context.source,
              let identity = try await SSOIdentity.find(id, on: BillingController.database(req)),
              identity.$user.id == claim.userID, TokenHasher.constantTimeEquals(identity.subject, subject) else { throw Self.denied(req) }
    }

    private func finishProof(_ req: Request, claim: Claim, authenticatedAt: Date) async throws -> Response {
        let store = try AccountCredentialController.store(req), clock = req.application.socialLoginClock
        let binding = try claim.context.actionBinding(sessionHash: sessionHash(req, tokens: store.tokens), bindingHash: store.tokens.hash(claim.browser), origin: origin(req))
        let proof = try await BillingController.database(req).transaction { tx in
            let proof = try await store.issueVerified(source: claim.context.source, userID: claim.userID, binding: binding,
                verifiedAt: authenticatedAt, on: tx, clock: clock)
            guard let row = try await AuthenticationChallenge.find(claim.row.id, on: tx), row.$user.id == claim.userID,
                  row.purpose == claim.purpose.rawValue, row.attempts == 1, row.tokenHash == claim.row.tokenHash,
                  row.context == claim.row.context, row.expiresAt > clock() else { throw Self.denied(req) }
            try await row.delete(on: tx)
            return proof
        }
        let response = AccountSocialProofController.returnToAccount(req, origin: claim.context.origin, locale: claim.context.intent.locale, intentID: claim.context.intent.id, result: "ready")
        try await AccountSocialProofController().setProof(req, response: response, proof: proof, userID: claim.userID, browser: claim.browser)
        return response
    }

    private func retire(_ req: Request, row candidate: AuthenticationChallenge, userID: UUID) async throws {
        try await BillingController.database(req).transaction { tx in
            guard try await User.find(userID, on: tx) != nil else { return }
            _ = try await AccountSecurityStore.lockUser(userID, on: tx)
            if let row = try await AuthenticationChallenge.find(candidate.id, on: tx), row.$user.id == userID,
               row.tokenHash == candidate.tokenHash { try await row.delete(on: tx) }
            try await AccountActionProofStore.audit("account.sso.reauthentication.failed", userID: userID, denied: true, on: tx)
        }
    }

    func oidcCallbackIfPresent(_ req: Request) async throws -> Response? {
        let production = req.application.environment == .production
        guard req.cookies[AccountCredentialController.Cookie.bindingName(production: production)] != nil,
              let tokens = req.application.tokenHasher, let db = try? BillingController.database(req) else { return nil }
        let items = URLComponents(string: req.url.string)?.queryItems ?? []
        func single(_ name: String) -> String? { let values = items.filter { $0.name == name }; return values.count == 1 ? values[0].value : nil }
        guard let state = single("state"), (1...256).contains(state.utf8.count),
              let candidate = try await AuthenticationChallenge.query(on: db).filter(\.$tokenHash == tokens.hash(state))
                .filter(\.$purpose == AccountChallengePurpose.ssoReauthentication.rawValue).first() else { return nil }
        let origin = try self.origin(req), hint = displayHint(req, row: candidate, purpose: .ssoReauthentication, origin: origin); var claimed: Claim?
        do {
            let hash = try sessionHash(req, tokens: tokens)
            guard let actor = try await req.sessionStore?.resolveActor(tokenHash: hash, now: req.application.socialLoginClock()),
                  candidate.$user.id == actor.userID else { throw Self.denied(req) }
            req.authenticatedActor = actor
            let code = single("code"), error = single("error")
            guard items.filter({ $0.name == "code" }).count <= 1, items.filter({ $0.name == "error" }).count <= 1,
                  (code == nil) != (error == nil), code != "", error != "", (code?.utf8.count ?? 0) <= 8192, (error?.utf8.count ?? 0) <= 256 else { throw Self.denied(req) }
            let claim = try await self.claim(req, candidate: candidate, kind: .oidc); claimed = claim
            if let error {
                try await retire(req, row: claim.row, userID: claim.userID); claimed = nil
                return AccountSocialProofController.returnToAccount(req, origin: origin, locale: claim.context.intent.locale,
                    intentID: claim.context.intent.id, result: error == "access_denied" ? "canceled" : "failed")
            }
            let config = try await self.config(req, claim: claim), clock = req.application.socialLoginClock
            guard case let .authorization(verifier?, nonce) = claim.context.payload, let code else { throw Self.denied(req) }
            let doc = try await SSOController().discovery(config, req: req)
            var form = ["grant_type": "authorization_code", "code": code, "client_id": config.clientID,
                "redirect_uri": try SSOController().redirectURI(req), "code_verifier": verifier]
            var authorization: String?
            if let secret = config.clientSecret {
                let plain = String(decoding: try tokens.openSSO(secret, organizationID: config.$organization.id), as: UTF8.self)
                let methods = doc.token_endpoint_auth_methods_supported ?? ["client_secret_basic"]
                if methods.contains("client_secret_basic") { authorization = OIDCTransport.basic(clientID: config.clientID, secret: plain) }
                else if methods.contains("client_secret_post") { form["client_secret"] = plain }
                else { throw Self.denied(req) }
            }
            struct Token: Decodable { let id_token: String }
            let token = try JSONDecoder().decode(Token.self, from: await req.application.oidcTransport.send(doc.token_endpoint, form, authorization))
            let keys = try JSONDecoder().decode(OIDCJWKS.self, from: await req.application.oidcTransport.send(doc.jwks_uri, nil, nil))
            let identity = try OIDCIdentity.verifyFresh(token.id_token, keys: keys.keys, issuer: config.issuer, clientID: config.clientID, nonce: nonce,
                allowedDomains: config.allowedDomains, startedAt: Date(timeIntervalSince1970: Double(claim.context.issuedAt)), now: clock())
            try await verifySubject(req, claim: claim, subject: identity.sub)
            return try await finishProof(req, claim: claim, authenticatedAt: identity.authenticatedAt)
        } catch {
            if let claimed { try await retire(req, row: claimed.row, userID: claimed.userID) }
            else if let actor = req.authenticatedActor, try await AuthenticationChallenge.find(candidate.id, on: db) != nil {
                try await AccountActionProofStore.audit("account.sso.reauthentication.failed", userID: actor.userID, denied: true, on: db)
            }
            return AccountSocialProofController.returnToAccount(req, origin: origin, locale: hint.locale, intentID: hint.intentID, result: "failed")
        }
    }

    func samlCallbackIfPresent(_ req: Request) async throws -> Response? {
        let production = req.application.environment == .production
        guard req.cookies[AccountCredentialController.Cookie.bindingName(production: production)] != nil,
              let tokens = req.application.tokenHasher, let db = try? BillingController.database(req),
              req.headers.contentType == .urlEncodedForm, let form = try? req.content.decode(SAMLForm.self),
              (1...256).contains(form.RelayState.utf8.count),
              let candidate = try await AuthenticationChallenge.query(on: db).filter(\.$tokenHash == tokens.hash(form.RelayState))
                .filter(\.$purpose == AccountChallengePurpose.ssoReauthentication.rawValue).first() else { return nil }
        let origin = try self.origin(req), hint = displayHint(req, row: candidate, purpose: .ssoReauthentication, origin: origin); var claimed: Claim?
        do {
            guard let body = req.body.data, let raw = body.getString(at: body.readerIndex, length: body.readableBytes) else { throw Self.denied(req) }
            let items = URLComponents(string: "https://form.invalid/?" + raw)?.queryItems ?? []
            guard items.filter({ $0.name == "RelayState" }).count == 1, items.filter({ $0.name == "SAMLResponse" }).count == 1,
                  form.SAMLResponse.utf8.count <= 349_528 else { throw Self.denied(req) }
            let claim = try await self.claim(req, candidate: candidate, kind: .saml); claimed = claim
            guard let bytes = Data(base64Encoded: form.SAMLResponse), bytes.count <= 262_144 else { throw Self.denied(req) }
            let config = try await self.config(req, claim: claim), urls = try SSOController().samlURLs(req)
            guard let pem = config.idpCertificatePEM, case let .authorization(_, nonce) = claim.context.payload else { throw Self.denied(req) }
            let identity = try SAMLIdentity.verifyFresh(bytes, certificatePEM: pem, issuer: config.issuer, acs: urls.acs, entityID: urls.entityID,
                requestID: nonce, allowedDomains: config.allowedDomains, startedAt: Date(timeIntervalSince1970: Double(claim.context.issuedAt)), now: req.application.socialLoginClock())
            try await verifySubject(req, claim: claim, subject: identity.sub)
            return try await stageSAML(req, claim: claim, authenticatedAt: identity.authenticatedAt)
        } catch {
            if let claimed { try await retire(req, row: claimed.row, userID: claimed.userID) }
            return AccountSocialProofController.returnToAccount(req, origin: origin, locale: hint.locale, intentID: hint.intentID, result: "failed")
        }
    }

    private func stageSAML(_ req: Request, claim: Claim, authenticatedAt: Date) async throws -> Response {
        let store = try AccountCredentialController.store(req), clock = req.application.socialLoginClock, pending = store.tokens.generate()
        try await BillingController.database(req).transaction { tx in
            let user = try await AccountSecurityStore.lockUser(claim.userID, on: tx)
            guard let row = try await AuthenticationChallenge.find(claim.row.id, on: tx), row.$user.id == claim.userID, row.attempts == 1,
                  row.purpose == AccountChallengePurpose.ssoReauthentication.rawValue, row.tokenHash == claim.row.tokenHash,
                  row.context == claim.row.context, try await store.currentSessionExpiry(userID: claim.userID, hash: claim.context.sessionHash, on: tx, clock: clock) != nil,
                  try await store.sourceIsUsable(claim.context.source, user: user, on: tx, now: clock()) else { throw Self.denied(req) }
            let context = AccountSSOProofContext(version: 1, intent: claim.context.intent, source: claim.context.source, protocolKind: .saml,
                origin: claim.context.origin, sessionHash: claim.context.sessionHash, bindingHash: claim.context.bindingHash,
                issuedAt: claim.context.issuedAt, expiresAt: claim.context.expiresAt,
                payload: .verified(authenticatedAt: Int64(authenticatedAt.timeIntervalSince1970.rounded(.down))))
            row.context = try context.seal(tokens: store.tokens, id: row.requireID(), userID: claim.userID, purpose: .ssoResult, now: clock())
            row.purpose = AccountChallengePurpose.ssoResult.rawValue; row.tokenHash = pending.hash; try await row.update(on: tx)
            try await AccountActionProofStore.audit("account.sso.assertion.verified", userID: claim.userID, on: tx)
        }
        // The cross-site POST cannot establish which Lax session is currently selected in this browser.
        let response = req.redirect(to: claim.context.origin + "/api/account/reauth/sso/saml/complete", redirectType: .normal)
        response.status = .seeOther
        let production = req.application.environment == .production
        var cookie = AccountCredentialController.Cookie.make(pending.plaintext, expires: claim.row.expiresAt, production: production, now: clock()); cookie.isSecure = true
        response.cookies[Self.pendingName(production)] = cookie
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store"); response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }

    func completeSAML(_ req: Request) async throws -> Response {
        let production = req.application.environment == .production, store = try AccountCredentialController.store(req)
        guard let token = req.cookies[Self.pendingName(production)]?.string, (1...256).contains(token.utf8.count),
              let row = try await AuthenticationChallenge.query(on: BillingController.database(req)).filter(\.$tokenHash == store.tokens.hash(token))
                .filter(\.$purpose == AccountChallengePurpose.ssoResult.rawValue).first(), let userID = row.$user.id else { throw Self.denied(req) }
        let origin = try self.origin(req), browser = try self.browser(req), hint = displayHint(req, row: row, purpose: .ssoResult, origin: origin)
        var claimed: Claim?
        let response: Response
        do {
            let context = try AccountSSOProofContext.open(row, tokens: store.tokens, purpose: .ssoResult, now: req.application.socialLoginClock())
            guard context.matchesBrowser(origin: origin, bindingHash: store.tokens.hash(browser)) else { throw Self.denied(req) }
            let claim = Claim(row: row, context: context, userID: userID, browser: browser, purpose: .ssoResult); claimed = claim
            guard try OrgController.actor(req).userID == userID, case let .verified(authenticatedAt) = context.payload else { throw Self.denied(req) }
            response = try await finishProof(req, claim: claim, authenticatedAt: Date(timeIntervalSince1970: Double(authenticatedAt)))
        } catch {
            if claimed != nil || hint.intentID != nil { try await retire(req, row: row, userID: userID) }
            response = AccountSocialProofController.returnToAccount(req, origin: origin, locale: hint.locale, intentID: hint.intentID, result: "failed")
        }
        response.cookies[Self.pendingName(production)] = AccountCredentialController.Cookie.clear(production: production)
        return response
    }
}
