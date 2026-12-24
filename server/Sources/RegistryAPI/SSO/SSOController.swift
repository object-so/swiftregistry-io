import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct SSOSettings: Content {
    var protocolName: String
    var enabled: Bool
    var enforced: Bool
    var issuer: String
    var clientID: String
    var clientSecret: String?
    var discoveryURL: String
    var verifiedDomain: String?
    var allowedDomains: [String]
    var hasClientSecret: Bool?
    var ssoURL: String?
    var idpCertificatePEM: String?
    enum CodingKeys: String, CodingKey {
        case ssoURL = "sso_url", idpCertificatePEM = "idp_certificate_pem"
        case protocolName = "protocol", enabled, enforced, issuer
        case clientID = "client_id", clientSecret = "client_secret", discoveryURL = "discovery_url"
        case verifiedDomain = "verified_domain", allowedDomains = "allowed_domains", hasClientSecret = "has_client_secret"
    }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        protocolName = try c.decode(String.self, forKey: .protocolName)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        enforced = try c.decode(Bool.self, forKey: .enforced)
        issuer = try c.decode(String.self, forKey: .issuer)
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? ""
        discoveryURL = try c.decodeIfPresent(String.self, forKey: .discoveryURL) ?? ""
        clientSecret = try c.decodeIfPresent(String.self, forKey: .clientSecret)
        allowedDomains = try c.decode([String].self, forKey: .allowedDomains)
        verifiedDomain = nil; hasClientSecret = nil
        ssoURL = try c.decodeIfPresent(String.self, forKey: .ssoURL)
        idpCertificatePEM = try c.decodeIfPresent(String.self, forKey: .idpCertificatePEM)
    }
    init(_ row: OrganizationSSO?) {
        protocolName = row?.protocolName ?? "oidc"; enabled = row?.enabled ?? false; enforced = row?.enforced ?? false
        issuer = row?.issuer ?? ""; clientID = row?.clientID ?? ""; discoveryURL = row?.discoveryURL ?? ""
        verifiedDomain = row?.verifiedDomain; allowedDomains = row?.allowedDomains ?? []
        ssoURL = row?.protocolName == "saml" ? row?.discoveryURL : nil
        idpCertificatePEM = row?.idpCertificatePEM
        clientSecret = nil; hasClientSecret = row?.clientSecret != nil
    }
}

private struct SSOStartReturnKey: StorageKey { typealias Value = String }

struct SSOController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let settings = routes.grouped(AccountSecurityBoundary(), SessionGuard(), DashboardCSRFGuard()).grouped("api", "orgs", ":id", "sso")
        settings.get(use: get); settings.put(use: put)
        let login = routes.grouped(AccountSecurityBoundary()).grouped("api", "sso")
        login.get(":orgSlug", "start", use: start)
        login.grouped(DashboardCSRFGuard()).on(.POST, ":orgSlug", "start", body: .collect(maxSize: "4kb"), use: startWithReturn)
        login.get("callback", use: callback)
        login.on(.POST, "saml", "acs", body: .collect(maxSize: "1mb"), use: samlACS)
    }
    static func denied(_ req: Request) -> RegistryAbort { RegistryAbort(.unauthorized(detail: "SSO 인증을 완료할 수 없습니다.", instance: req.url.path)) }
    static func entitlement(_ org: UUID, on db: any Database, path: String, now: Date = Date()) async throws {
        let sub = try await OrganizationSubscription.query(on: db).filter(\.$organization.$id == org).first()
        guard (sub?.effectiveTier(now: now) ?? .free).limits.sso else { throw RegistryAbort(.forbidden(detail: "요금제 한도", instance: path)) }
    }
    static func audit(_ action: String, org: UUID, user: User, on db: any Database) async throws {
        let organization = try await Organization.find(org, on: db)
        try await AuditEvent(organizationID: org, organizationLabel: organization?.slug,
            actorID: user.requireID(), actorLabel: user.email, action: action,
            subject: user.email, outcome: .success).create(on: db)
    }
    static func lock(_ org: UUID, on db: any Database) async throws {
        guard let sql = db as? any SQLDatabase else { throw RegistryAbort(.serviceUnavailable(instance: "/api/sso")) }
        // Same owner-row lock as organization management, preventing role-change TOCTOU.
        try await sql.raw("SELECT id FROM memberships WHERE organization_id = \(bind: org) AND role = 'owner' ORDER BY user_id FOR UPDATE").run()
    }
    static func lockConfiguration(_ org: UUID, on db: any Database) async throws {
        try await PublishJobs.sql(db).raw("SELECT id FROM organization_sso WHERE organization_id = \(bind: org) FOR UPDATE").run()
    }
    func owner(_ req: Request, db: any Database) async throws -> UUID {
        let id = try OrgController.uuidParam(req, "id"), actor = try OrgController.actor(req)
        try await Self.lock(id, on: db)
        guard try await Membership.query(on: db).filter(\.$organization.$id == id).filter(\.$user.$id == actor.userID).filter(\.$role == .owner).first() != nil else {
            throw RegistryAbort(.forbidden(detail: "owner만 SSO를 설정할 수 있습니다.", instance: req.url.path))
        }
        try await Self.entitlement(id, on: db, path: req.url.path)
        return id
    }
    func get(_ req: Request) async throws -> Response {
        try await BillingController.database(req).transaction { db in
            let id = try await owner(req, db: db)
            return try BillingController.response(SSOSettings(try await OrganizationSSO.query(on: db).filter(\.$organization.$id == id).first()))
        }
    }
    func put(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body: SSOSettings
        do { body = try req.content.decode(SSOSettings.self) }
        catch { throw RegistryAbort(.badRequest(detail: "SSO 설정 형식이 올바르지 않습니다.", instance: req.url.path)) }
        guard ["oidc", "saml"].contains(body.protocolName) else { throw Self.denied(req) }
        let saml = body.protocolName == "saml"
        if saml {
            guard !body.issuer.isEmpty, body.issuer.utf8.count <= 2048,
                  let url = body.ssoURL, url.utf8.count <= 4096, (try? OIDCIdentity.httpsURL(url)) != nil,
                  let pem = body.idpCertificatePEM, (try? SAMLIdentity.pinnedKey(pem, now: Date())) != nil else { throw Self.denied(req) }
        }
        guard let tokens = req.application.tokenHasher else { throw RegistryAbort(.serviceUnavailable(instance: "/api/sso")) }
        return try await BillingController.database(req).transaction { db in
            let requestedOrg = try OrgController.uuidParam(req, "id"), caller = try OrgController.actor(req).userID
            guard try await Membership.query(on: db).filter(\.$organization.$id == requestedOrg).filter(\.$user.$id == caller).filter(\.$role == .owner).first() != nil
            else { throw RegistryAbort(.forbidden(detail: "owner만 SSO를 설정할 수 있습니다.", instance: req.url.path)) }
            try await Self.lockConfiguration(requestedOrg, on: db)
            let snapshot: Set<UUID>?
            if body.enabled && body.enforced {
                do { snapshot = try await SSOEmergencyPolicy.lockAccounts(OrgController.uuidParam(req, "id"), caller: OrgController.actor(req).userID, on: db) }
                catch OrgStoreError.notFound { throw RegistryAbort(.forbidden(detail: "owner만 SSO를 설정할 수 있습니다.", instance: req.url.path)) }
            } else { snapshot = nil }
            let id = try await owner(req, db: db)
            guard saml || (body.issuer.utf8.count <= 2048 && (try? OIDCIdentity.httpsURL(body.issuer)) != nil && (try? OIDCIdentity.httpsURL(body.discoveryURL)) != nil && !body.clientID.isEmpty), body.clientID.count <= 256, (body.clientSecret?.utf8.count ?? 0) <= 8192,
                  !body.allowedDomains.isEmpty, body.allowedDomains.count <= 32,
                  body.allowedDomains.allSatisfy({ $0 == $0.lowercased() && !$0.contains("@") && EmailNormalization.isValid("sso@" + $0) }),
                  !body.enforced || body.enabled else { throw RegistryAbort(.unprocessableEntity(detail: "HTTPS URL, 클라이언트 ID와 허용 도메인을 확인하세요.", instance: req.url.path)) }
            let existing = try await OrganizationSSO.query(on: db).filter(\.$organization.$id == id).first()
            if let snapshot, !(existing?.enabled == true && existing?.enforced == true) {
                try await SSOEmergencyPolicy.requirePrepared(id, snapshot: snapshot, on: db, path: req.url.path)
            }
            let row = existing ?? OrganizationSSO()
            // 신뢰 설정이 바뀌면 이전 IdP로 만든 연결을 지운다(새 IdP가 같은 sub를 재사용해 계정을 가져가지 못하게).
            if let existing, existing.protocolName != body.protocolName || existing.issuer != body.issuer || existing.clientID != (saml ? "" : body.clientID) || existing.discoveryURL != (saml ? body.ssoURL! : body.discoveryURL) || existing.idpCertificatePEM != body.idpCertificatePEM {
                try await SSOIdentity.query(on: db).filter(\.$organization.$id == id).delete()
            }
            row.$organization.id = id; row.protocolName = body.protocolName; row.enabled = body.enabled; row.enforced = body.enforced
            row.issuer = body.issuer; row.clientID = saml ? "" : body.clientID; row.discoveryURL = saml ? body.ssoURL! : body.discoveryURL
            row.idpCertificatePEM = saml ? body.idpCertificatePEM : nil
            if saml { row.clientSecret = nil }
            row.allowedDomains = Array(Set(body.allowedDomains)).sorted(); row.revision = UUID()
            // Domain ownership is never asserted by a client-supplied boolean/string. No DNS proof service exists yet.
            row.verifiedDomain = existing?.verifiedDomain
            if !saml, let secret = body.clientSecret { row.clientSecret = secret.isEmpty ? nil : try tokens.sealSSO(Data(secret.utf8), organizationID: id) }
            if existing == nil { try await row.create(on: db) } else { try await row.update(on: db) }
            try await SSOAttempt.query(on: db).filter(\.$organization.$id == id).delete()
            let user = try await User.find(OrgController.actor(req).userID, on: db)
            if let user { try await Self.audit("sso.configuration.updated", org: id, user: user, on: db) }
            return try BillingController.response(SSOSettings(row))
        }
    }
    func discovery(_ row: OrganizationSSO, req: Request) async throws -> OIDCDiscovery {
        let doc = try JSONDecoder().decode(OIDCDiscovery.self, from: await req.application.oidcTransport.send(row.discoveryURL, nil, nil))
        guard doc.issuer == row.issuer, doc.response_types_supported.contains("code"), doc.code_challenge_methods_supported.contains("S256") else { throw Self.denied(req) }
        for endpoint in [doc.authorization_endpoint, doc.token_endpoint, doc.jwks_uri] { _ = try OIDCIdentity.httpsURL(endpoint) }
        return doc
    }
    func redirectURI(_ req: Request) throws -> String {
        if req.application.environment == .testing, let override = req.application.ssoCallbackOverride { return override }
        let (origin, _) = try PasskeyController().configuration(req)
        return origin + "/api/sso/callback"
    }
    struct InvitationStart: Content { let returnTo: String }
    struct AuthorizationStart: Content { let authorizationURL: String }

    func startWithReturn(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(InvitationStart.self)
        do { req.storage[SSOStartReturnKey.self] = try SSOLoginContext.validatedReturn(body.returnTo) }
        catch { throw RegistryAbort(.unprocessableEntity(detail: "Invalid SSO return path.", instance: req.url.path)) }
        let response = try await start(req)
        guard let destination = response.headers.first(name: .location) else { throw Self.denied(req) }
        response.status = .ok
        response.headers.remove(name: .location)
        try response.content.encode(AuthorizationStart(authorizationURL: destination))
        return response
    }

    func sealLoginContext(_ req: Request, organizationID: UUID, protocolName: String, verifier: String) throws -> Data {
        guard let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        let (origin, _) = try PasskeyController().configuration(req)
        let locale: String? = req.method == .GET ? req.query["locale"] : nil
        let preferred: String?
        do { preferred = try SSOLoginContext.validatedLocale(locale) }
        catch { throw RegistryAbort(.badRequest(detail: "Unsupported SSO locale.", instance: req.url.path)) }
        return try SSOLoginContext.seal(verifier: verifier, protocolName: protocolName, origin: origin,
            returnTo: req.storage[SSOStartReturnKey.self], locale: preferred, tokens: tokens, organizationID: organizationID)
    }

    func openLoginContext(_ req: Request, attempt: SSOAttempt, protocolName: String) throws -> SSOLoginContext {
        guard let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        let (origin, _) = try PasskeyController().configuration(req)
        return try SSOLoginContext.open(attempt.verifier, protocolName: protocolName, origin: origin,
            tokens: tokens, organizationID: attempt.$organization.id)
    }

    func start(_ req: Request) async throws -> Response {
        guard let slug = req.parameters.get("orgSlug"), let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        let db = try BillingController.database(req)
        guard let org = try await Organization.query(on: db).filter(\.$slug == slug).first(),
              let row = try await OrganizationSSO.query(on: db).filter(\.$organization.$id == org.requireID()).first(), row.enabled, ["oidc", "saml"].contains(row.protocolName) else { throw Self.denied(req) }
        try await Self.entitlement(org.requireID(), on: db, path: req.url.path)
        if row.protocolName == "saml" { return try await samlStart(req, org: org, config: row) }
        let doc: OIDCDiscovery
        let redirect: String
        do { redirect = try redirectURI(req); doc = try await discovery(row, req: req) }
        catch {
            // IdP 응답 내용은 남기지 않고 실패 종류만 기록한다.
            req.logger.warning("SSO 시작 실패: \(String(describing: type(of: error))) \(String(describing: error).prefix(80))")
            throw Self.denied(req)
        }
        let state = tokens.generate(), binding = tokens.generate(), verifier = tokens.generate().plaintext, nonce = tokens.generate().plaintext
        let attempt = SSOAttempt()
        attempt.$organization.id = try org.requireID(); attempt.revision = row.revision; attempt.stateHash = state.hash
        attempt.bindingHash = binding.hash; attempt.nonce = nonce
        attempt.verifier = try sealLoginContext(req, organizationID: org.requireID(), protocolName: "oidc", verifier: verifier)
        attempt.expiresAt = Date().addingTimeInterval(600)
        try await SSOAttempt.query(on: db).filter(\.$expiresAt < Date()).delete()
        try await attempt.create(on: db)
        var url = URLComponents(string: doc.authorization_endpoint)!
        let reserved = Set(["response_type", "client_id", "redirect_uri", "scope", "state", "nonce", "code_challenge", "code_challenge_method"])
        guard !(url.queryItems ?? []).contains(where: { reserved.contains($0.name) }) else { throw Self.denied(req) }
        url.queryItems = (url.queryItems ?? []) + ["response_type": "code", "client_id": row.clientID, "redirect_uri": redirect, "scope": "openid email", "state": state.plaintext, "nonce": nonce, "code_challenge": OIDCIdentity.challenge(verifier), "code_challenge_method": "S256"].map { URLQueryItem(name: $0.key, value: $0.value) }
        let response = req.redirect(to: url.string!, redirectType: .normal)
        response.cookies["swr_sso"] = .init(string: binding.plaintext, maxAge: 600, path: "/api/sso", isSecure: req.application.environment == .production, isHTTPOnly: true, sameSite: .lax)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }
    func callback(_ req: Request) async throws -> Response {
        if let response = try await AccountSSOProofController().oidcCallbackIfPresent(req) { return response }
        struct Query: Decodable { let state: String; let code: String }
        guard let q = try? req.query.decode(Query.self), q.state.count <= 256, !q.code.isEmpty, q.code.count <= 8192,
              let binding = req.cookies["swr_sso"]?.string, let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        let db = try BillingController.database(req)
        // Consume in a committed transaction BEFORE network/token validation; failures cannot revive a request.
        let attempt: SSOAttempt? = try await db.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw RegistryAbort(.serviceUnavailable(instance: "/api/sso")) }
            let hash = tokens.hash(q.state)
            try await sql.raw("SELECT id FROM sso_attempts WHERE state_hash = \(bind: hash) FOR UPDATE").run()
            guard let row = try await SSOAttempt.query(on: tx).filter(\.$stateHash == hash).first(),
                  TokenHasher.constantTimeEquals(row.bindingHash, tokens.hash(binding)) else { return nil }
            try await row.delete(on: tx)
            return row.expiresAt > Date() ? row : nil
        }
        guard let attempt else { throw Self.denied(req) }
        do {
            let org = attempt.$organization.id
            guard let config = try await OrganizationSSO.query(on: db).filter(\.$organization.$id == org).first(), config.enabled, config.protocolName == "oidc", config.revision == attempt.revision else { throw Self.denied(req) }
            try await Self.entitlement(org, on: db, path: req.url.path)
            let context = try openLoginContext(req, attempt: attempt, protocolName: "oidc")
            let verifier = context.verifier
            let doc = try await discovery(config, req: req)
            var form = ["grant_type": "authorization_code", "code": q.code, "client_id": config.clientID, "redirect_uri": try redirectURI(req), "code_verifier": verifier]
            var authorization: String?
            if let encrypted = config.clientSecret {
                let secret = String(decoding: try tokens.openSSO(encrypted, organizationID: org), as: UTF8.self)
                let methods = doc.token_endpoint_auth_methods_supported ?? ["client_secret_basic"]
                if methods.contains("client_secret_basic") {
                    authorization = OIDCTransport.basic(clientID: config.clientID, secret: secret)
                } else if methods.contains("client_secret_post") { form["client_secret"] = secret }
                else { throw Self.denied(req) }
            }
            struct Token: Decodable { let id_token: String }
            let token = try JSONDecoder().decode(Token.self, from: await req.application.oidcTransport.send(doc.token_endpoint, form, authorization))
            let jwks = try JSONDecoder().decode(OIDCJWKS.self, from: await req.application.oidcTransport.send(doc.jwks_uri, nil, nil))
            let identity = try OIDCIdentity.verify(token.id_token, keys: jwks.keys, issuer: config.issuer, clientID: config.clientID, nonce: attempt.nonce, allowedDomains: config.allowedDomains, now: Date())
            return try await finish(req, attempt: attempt, config: config, email: identity.email, subject: identity.sub,
                returnTo: context.returnTo, locale: context.locale)
        } catch { throw Self.denied(req) }
    }

    /// Shared with OIDC: identical JIT, enforcement, audit and session rules.
    func finish(_ req: Request, attempt: SSOAttempt, config: OrganizationSSO, email: String, subject: String,
                returnTo: String? = nil, locale: String? = nil) async throws -> Response {
        guard let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        let destination = try SSOLoginContext.destination(returnTo: returnTo, locale: locale)
        let db = try BillingController.database(req), org = attempt.$organization.id
        let generated = tokens.generate(), expires = Date().addingTimeInterval(SessionCookie.ttl)
        let actor = try await db.transaction { tx -> AuthenticatedActor? in
            // Serialize SSO configuration updates and JIT creation without locking network calls.
            try await Self.lock(org, on: tx)
            guard let current = try await OrganizationSSO.query(on: tx).filter(\.$organization.$id == org).first(), current.enabled, current.revision == attempt.revision else { throw Self.denied(req) }
            try await Self.entitlement(org, on: tx, path: req.url.path)
            guard let sql = tx as? any SQLDatabase else { throw RegistryAbort(.serviceUnavailable(instance: "/api/sso")) }
            try await sql.raw("SELECT pg_advisory_xact_lock(hashtext(\(bind: "sso-email:" + email)))").run()
            let user: User
            if let linked = try await SSOIdentity.query(on: tx)
                .filter(\.$organization.$id == org).filter(\.$issuer == config.issuer).filter(\.$subject == subject).first() {
                guard let existing = try await User.find(linked.$user.id, on: tx),
                      try await Membership.query(on: tx).filter(\.$user.$id == existing.requireID()).filter(\.$organization.$id == org).first() != nil else { throw Self.denied(req) }
                user = existing
            } else {
                if let existing = try await User.query(on: tx).filter(\.$email == email).first() {
                    let organization = try await Organization.find(org, on: tx)
                    try await AuditEvent(organizationID: org, organizationLabel: organization?.slug,
                        action: "sso.login.denied_existing_account", subject: existing.email, outcome: .denied).create(on: tx)
                    // Commit the denial audit without issuing a session or linking the account.
                    return nil
                }
                guard let verifiedDomain = current.verifiedDomain,
                      email.split(separator: "@").last.map(String.init) == verifiedDomain else { throw Self.denied(req) }
                user = User(email: email, name: String(email.split(separator: "@")[0]))
                try await user.create(on: tx)
                try await Membership(userID: user.requireID(), organizationID: org, role: .member).create(on: tx)
                // JIT 허용과 전역 이메일 인증은 별개다. 초대 수락·복구는 별도 인증이 필요하다.
                try await SSOIdentity(organizationID: org, issuer: config.issuer, subject: subject, userID: user.requireID()).create(on: tx)
                try await Self.audit("sso.jit.created", org: org, user: user, on: tx)
            }
            // 이 사용자가 SSO를 강제하는 다른 조직에도 속해 있으면 이 조직의 IdP만으로는 로그인시키지 않는다.
            let otherOrgs = try await Membership.query(on: tx).filter(\.$user.$id == user.requireID()).filter(\.$organization.$id != org).all().map { $0.$organization.id }
            if !otherOrgs.isEmpty, try await OrganizationSSO.query(on: tx).filter(\.$organization.$id ~~ otherOrgs).filter(\.$enabled == true).filter(\.$enforced == true).count() > 0 {
                throw Self.denied(req)
            }
            try await Self.audit("sso.login.succeeded", org: org, user: user, on: tx)
            return try await AccountSecurityStore.issue(.init(userID: user.requireID(), tokenHash: generated.hash, expiresAt: expires), user: user, on: tx)
        }
        guard let actor else { throw Self.denied(req) }
        let response = try AuthController.sessionResponse(req, actor: actor, token: generated.plaintext, expires: expires)
        response.status = .seeOther; response.headers.replaceOrAdd(name: .location, value: destination)
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        response.cookies["swr_sso"] = .init(string: "", maxAge: 0, path: "/api/sso", isSecure: req.application.environment == .production, isHTTPOnly: true, sameSite: .lax)
        return response
    }

}
