import Crypto
import Fluent
import FluentPostgresDriver
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import RegistryCore
import X509
import _CryptoExtras
import XCTVapor
@testable import RegistryAPI

final class AccountSSOProofHTTPDBTests: XCTestCase {
    private let origin = "https://console.fixture.invalid", host = "console.fixture.invalid"
    private actor IdP {
        enum Mode: Sendable { case normal, missingTime, stale, wrongSubject, equivalentSubject, wrongNonce }
        let now: Date, subject: String, pem: String
        private let ec = P256.Signing.PrivateKey()
        private let rsa: _RSA.Signing.PrivateKey
        private var nonce = "", challenge = "", calls = 0, mode = Mode.normal
        private var beforeToken: (@Sendable () async throws -> Void)?
        init(now: Date, subject: String) throws {
            self.now = now; self.subject = subject
            let key = try _RSA.Signing.PrivateKey(keySize: .bits2048); rsa = key
            let name = try DistinguishedName { CommonName("SSO proof fixture") }
            let cert = try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                notValidBefore: now.addingTimeInterval(-600), notValidAfter: now.addingTimeInterval(3600),
                issuer: name, subject: name, signatureAlgorithm: .sha256WithRSAEncryption,
                extensions: Certificate.Extensions {}, issuerPrivateKey: .init(key))
            pem = try cert.serializeAsPEM().pemString
        }
        func prepare(nonce: String, challenge: String) { self.nonce = nonce; self.challenge = challenge }
        func setMode(_ mode: Mode) { self.mode = mode }
        func hook(_ value: @escaping @Sendable () async throws -> Void) { beforeToken = value }
        func tokenCalls() -> Int { calls }
        func send(_ url: String, _ form: [String: String]?, _ authorization: String?) async throws -> Data {
            if url == "https://idp.example.test/discovery" {
                return try JSONEncoder().encode(OIDCDiscovery(issuer: "https://idp.example.test", authorization_endpoint: "https://idp.example.test/authorize",
                    token_endpoint: "https://idp.example.test/token", jwks_uri: "https://idp.example.test/jwks", response_types_supported: ["code"], code_challenge_methods_supported: ["S256"]))
            }
            if url == "https://idp.example.test/jwks" {
                let raw = ec.publicKey.x963Representation
                return try JSONEncoder().encode(OIDCJWKS(keys: [.init(kty: "EC", kid: "fixture", alg: "ES256", crv: "P-256",
                    x: OIDCIdentity.base64(raw.subdata(in: 1..<33)), y: OIDCIdentity.base64(raw.subdata(in: 33..<65)))]))
            }
            guard url == "https://idp.example.test/token", let verifier = form?["code_verifier"], OIDCIdentity.challenge(verifier) == challenge,
                  form?["grant_type"] == "authorization_code", form?["code"] == "fixture-code",
                  form?["redirect_uri"] == "https://console.fixture.invalid/api/sso/callback",
                  authorization == OIDCTransport.basic(clientID: "registry", secret: "fixture-client-secret") else { throw OIDCFailure.invalidIdentity }
            calls += 1
            if let beforeToken { try await beforeToken() }
            var payload: [String: Any] = ["iss": "https://idp.example.test", "sub": mode == .wrongSubject ? "someone-else" : mode == .equivalentSubject ? "user-e\u{0301}" : subject,
                "aud": "registry", "nonce": mode == .wrongNonce ? "wrong" : nonce, "email": "member@example.test", "email_verified": true,
                "iat": now.timeIntervalSince1970, "exp": now.timeIntervalSince1970 + 300]
            if mode != .missingTime { payload["auth_time"] = now.timeIntervalSince1970 - (mode == .stale ? 3600 : 1) }
            let header = OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": "fixture"]))
            let message = header + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: payload))
            let token = message + "." + OIDCIdentity.base64(try ec.signature(for: Data(message.utf8)).rawRepresentation)
            return try JSONSerialization.data(withJSONObject: ["id_token": token])
        }
        func saml(requestID: String) throws -> Data {
            let date = ISO8601DateFormatter(), ns = SAMLIdentity.assertion
            let xml = """
            <p:Response xmlns:p="urn:oasis:names:tc:SAML:2.0:protocol" xmlns:a="\(ns)" ID="_response" Version="2.0" Destination="https://console.fixture.invalid/api/sso/saml/acs" InResponseTo="\(requestID)"><a:Issuer>https://idp.example.test</a:Issuer><p:Status><p:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/></p:Status><a:Assertion ID="_assertion" Version="2.0"><a:Issuer>https://idp.example.test</a:Issuer><ds:Signature xmlns:ds="\(SAMLIdentity.ds)"><ds:SignedInfo><ds:CanonicalizationMethod Algorithm="\(SAMLIdentity.c14n)"/><ds:SignatureMethod Algorithm="\(SAMLIdentity.rsaSHA256)"/><ds:Reference URI="#_assertion"><ds:Transforms><ds:Transform Algorithm="\(SAMLIdentity.enveloped)"/><ds:Transform Algorithm="\(SAMLIdentity.c14n)"/></ds:Transforms><ds:DigestMethod Algorithm="\(SAMLIdentity.sha256)"/><ds:DigestValue/></ds:Reference></ds:SignedInfo><ds:SignatureValue/></ds:Signature><a:Subject><a:NameID>\(SAMLIdentity.escape(subject))</a:NameID><a:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer"><a:SubjectConfirmationData Recipient="https://console.fixture.invalid/api/sso/saml/acs" InResponseTo="\(requestID)" NotOnOrAfter="\(date.string(from: now.addingTimeInterval(300)))"/></a:SubjectConfirmation></a:Subject><a:Conditions NotBefore="\(date.string(from: now.addingTimeInterval(-60)))" NotOnOrAfter="\(date.string(from: now.addingTimeInterval(300)))"><a:AudienceRestriction><a:Audience>https://registry.fixture.invalid</a:Audience></a:AudienceRestriction></a:Conditions><a:AuthnStatement AuthnInstant="\(date.string(from: now.addingTimeInterval(-1)))"/><a:AttributeStatement><a:Attribute Name="email"><a:AttributeValue>member@example.test</a:AttributeValue></a:Attribute></a:AttributeStatement></a:Assertion></p:Response>
            """
            let doc = try SAMLIdentity.parse(Data(xml.utf8)), root = try XCTUnwrap(doc.rootElement())
            let assertion = try SAMLIdentity.one(root, "Assertion", ns), signature = try SAMLIdentity.one(assertion, "Signature", SAMLIdentity.ds)
            let info = try SAMLIdentity.one(signature, "SignedInfo", SAMLIdentity.ds), reference = try SAMLIdentity.one(info, "Reference", SAMLIdentity.ds)
            let digestNode = try SAMLIdentity.one(reference, "DigestValue", SAMLIdentity.ds)
            digestNode.stringValue = Data(SHA256.hash(data: try SAMLIdentity.canonicalize(assertion, excluding: signature))).base64EncodedString()
            let signatureNode = try SAMLIdentity.one(signature, "SignatureValue", SAMLIdentity.ds)
            signatureNode.stringValue = try rsa.signature(for: SHA256.hash(data: SAMLIdentity.canonicalize(info)), padding: .insecurePKCS1v1_5).rawRepresentation.base64EncodedString()
            return Data(doc.xmlString.utf8)
        }
    }
    private struct Fixture: Sendable {
        let app: Application, tokens: TokenHasher, user: User, org: Organization, identity: SSOIdentity, config: OrganizationSSO, idp: IdP
        let session: String
    }
    private struct Flow { let intent: AccountCredentialController.Intent; let state: String; let browser: String; let requestID: String? }
    private struct AdditionProof { let intent: AccountCredentialController.Intent; let proof: String; let browser: String }
    private struct KeyRegistration: Content { let intentID: UUID; let name: String; let credential: PasskeyRealmFixture.Payload.Credential }
    private struct ConfigUpdate: Content {
        let protocolName: String, issuer: String, clientID: String, discoveryURL: String
        let enabled: Bool, enforced: Bool
        let allowedDomains: [String]
        enum CodingKeys: String, CodingKey { case protocolName = "protocol", issuer, clientID = "client_id", discoveryURL = "discovery_url", enabled, enforced, allowedDomains = "allowed_domains" }
    }
    private func withDB(kind: String = "oidc", _ body: (Fixture) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1", let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable SSO proof PostgreSQL tests are not enabled") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: origin)!)
            app.registryBaseURL = try RegistryBaseURL.validated("https://registry.fixture.invalid", requireHTTPS: true)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations()); try await app.autoMigrate()
            let now = Date(), tokens = try TokenHasher(pepper: "sso-proof-http-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4); app.socialLoginClock = { now }; configureSessionStore(app)
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: AuthController())
            let user = User(email: "member@example.test", name: "Member"); try await user.create(on: app.db)
            let org = try Organization(name: "Proof", slug: "sso-proof-fixture"); try await org.create(on: app.db)
            try await Membership(userID: user.requireID(), organizationID: org.requireID(), role: .member).create(on: app.db)
            try await OrganizationSubscription(organizationID: org.requireID(), tier: .enterprise, customerKey: String(repeating: "x", count: 24), currentPeriodStart: now.addingTimeInterval(-60), currentPeriodEnd: now.addingTimeInterval(3600)).create(on: app.db)
            let idp = try IdP(now: now, subject: "user-\u{00e9}")
            let config = OrganizationSSO(); config.$organization.id = try org.requireID(); config.protocolName = kind; config.enabled = true; config.enforced = true
            config.issuer = "https://idp.example.test"; config.clientID = kind == "oidc" ? "registry" : ""; config.discoveryURL = "https://idp.example.test/" + (kind == "oidc" ? "discovery" : "saml")
            config.allowedDomains = ["example.test"]; config.revision = UUID()
            if kind == "saml" { config.idpCertificatePEM = await idp.pem; config.clientSecret = nil }
            else { config.idpCertificatePEM = nil; config.clientSecret = try tokens.sealSSO(Data("fixture-client-secret".utf8), organizationID: org.requireID()) }
            try await config.create(on: app.db)
            let identity = try SSOIdentity(organizationID: org.requireID(), issuer: config.issuer, subject: "user-\u{00e9}", userID: user.requireID()); try await identity.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
            app.oidcTransport = .init { url, form, authorization in try await idp.send(url, form, authorization) }
            try await body(Fixture(app: app, tokens: tokens, user: user, org: org, identity: identity, config: config, idp: idp, session: session.plaintext))
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func cookie(_ name: String, _ headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }
    private func start(_ f: Fixture, csrf: Bool = true, intent requested: AccountCredentialController.Intent? = nil) async throws -> Flow {
        let intent = requested ?? AccountCredentialController.Intent(id: UUID(), kind: .setPassword, target: nil, locale: "en")
        let response = try await f.app.sendRequest(.POST, "api/account/reauth/sso/\(try f.identity.requireID())", beforeRequest: { req async throws in
            req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
            req.headers.cookie = [SessionCookie.name: .init(string: f.session)]; if csrf { req.addCSRF(hasher: f.tokens) }
            try req.content.encode(intent)
        })
        XCTAssertEqual(response.status, .ok, "SSO proof start response: \(response.body.string)")
        let data = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any]
        let url = try XCTUnwrap(data?["authorizationURL"] as? String), components = try XCTUnwrap(URLComponents(string: url))
        XCTAssertEqual(data?["intentID"] as? String, intent.id.uuidString); XCTAssertNotNil(data?["expiresAt"] as? String)
        let items = components.queryItems ?? []
        let state = try XCTUnwrap(items.first(where: { $0.name == (f.config.protocolName == "saml" ? "RelayState" : "state") })?.value)
        let binding = try XCTUnwrap(cookie(AccountCredentialController.Cookie.bindingName(production: false), response.headers))
        var requestID: String?
        if f.config.protocolName == "oidc" {
            XCTAssertEqual(items.first(where: { $0.name == "max_age" })?.value, "0"); XCTAssertEqual(items.first(where: { $0.name == "prompt" })?.value, "login")
            XCTAssertEqual(items.first(where: { $0.name == "redirect_uri" })?.value, origin + "/api/sso/callback")
            await f.idp.prepare(nonce: try XCTUnwrap(items.first(where: { $0.name == "nonce" })?.value), challenge: try XCTUnwrap(items.first(where: { $0.name == "code_challenge" })?.value))
        } else {
            let encoded = try XCTUnwrap(items.first(where: { $0.name == "SAMLRequest" })?.value), bytes = try XCTUnwrap(Data(base64Encoded: encoded))
            XCTAssertEqual(bytes.first, 1)
            let doc = try SAMLIdentity.parse(Data(bytes.dropFirst(5))), root = try XCTUnwrap(doc.rootElement())
            XCTAssertEqual(try SAMLIdentity.attr(root, "ForceAuthn"), "true"); requestID = try SAMLIdentity.attr(root, "ID")
            XCTAssertTrue(response.headers[.setCookie].contains { $0.contains("SameSite=None") && $0.contains("Secure") })
        }
        return Flow(intent: intent, state: state, browser: binding, requestID: requestID)
    }
    private func callback(_ f: Fixture, flow: Flow, session: String? = nil, browser: String? = nil) async throws -> XCTHTTPResponse {
        try await f.app.sendRequest(.GET, "api/sso/callback?state=\(flow.state)&code=fixture-code", beforeRequest: { req async in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.cookie = [SessionCookie.name: .init(string: session ?? f.session), AccountCredentialController.Cookie.bindingName(production: false): .init(string: browser ?? flow.browser)]
        })
    }

    func testOIDCProofIsNotLoginAndCanSetFirstPasswordWithoutWeakeningSSO() async throws {
        try await withDB { f in
            let flow = try await self.start(f), response = try await self.callback(f, flow: flow)
            XCTAssertEqual(response.status, .seeOther); XCTAssertTrue(response.headers.first(name: .location)?.contains("reauth=ready") == true)
            XCTAssertNil(self.cookie(SessionCookie.name, response.headers))
            let proof = try XCTUnwrap(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
            let sessionsBefore = try await Session.query(on: f.app.db).count(); XCTAssertEqual(sessionsBefore, 1)
            let password = "new-sso-password-fixture"
            let changed = try await f.app.sendRequest(.POST, "api/account/password", beforeRequest: { req async throws in
                req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                req.headers.cookie = [SessionCookie.name: .init(string: f.session), AccountCredentialController.Cookie.proofName(production: false): .init(string: proof), AccountCredentialController.Cookie.bindingName(production: false): .init(string: flow.browser)]; req.addCSRF(hasher: f.tokens)
                try req.content.encode(AccountCredentialController.PasswordChange(intentID: flow.intent.id, new: password))
            })
            XCTAssertEqual(changed.status, .noContent); XCTAssertNotNil(self.cookie(SessionCookie.name, changed.headers))
            let user = try await User.find(f.user.requireID(), on: f.app.db); XCTAssertNotNil(user?.passwordHash)
            let hash = try XCTUnwrap(user?.passwordHash), verified = try await BcryptPasswordHasher(cost: 4).verify(password, against: hash); XCTAssertTrue(verified)
            let store = AccountActionProofStore(database: f.app.db, tokens: f.tokens, policy: .init(relyingPartyID: self.host, socialRevisions: [:]))
            let local = try await store.sourceIsUsable(.password(revision: AccountActionProofStore.passwordRevision(hash, tokens: f.tokens)), user: XCTUnwrap(user), on: f.app.db, now: f.app.socialLoginClock())
            XCTAssertFalse(local)
        }
    }

    func testWrongBrowserOrSessionCannotConsumeTheRealAttempt() async throws {
        for variant in ["browser", "same-user-session", "other-user-session"] {
            try await withDB { f in
                let flow = try await self.start(f), other = f.tokens.generate()
                var session = f.session, browser = flow.browser
                if variant == "browser" { browser = "wrong-browser" }
                else {
                    let user: User
                    if variant == "other-user-session" { user = User(email: "other@example.test", name: "Other"); try await user.create(on: f.app.db) }
                    else { user = f.user }
                    try await Session(userID: user.requireID(), tokenHash: other.hash, expiresAt: f.app.socialLoginClock().addingTimeInterval(3600)).create(on: f.app.db); session = other.plaintext
                }
                let rejected = try await self.callback(f, flow: flow, session: session, browser: browser)
                XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), rejected.headers))
                let row = try await AuthenticationChallenge.query(on: f.app.db).filter(\.$tokenHash == f.tokens.hash(flow.state)).first(); XCTAssertEqual(row?.attempts, 0)
                let accepted = try await self.callback(f, flow: flow); XCTAssertNotNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), accepted.headers))
                let replay = try await self.callback(f, flow: flow); XCTAssertEqual(replay.status, .unauthorized)
                let calls = await f.idp.tokenCalls(); XCTAssertEqual(calls, 1)
            }
        }
    }

    func testBadFreshnessOrDifferentSubjectCannotCreateAProofOrMergeEmail() async throws {
        for mode in [IdP.Mode.missingTime, .stale, .wrongSubject, .equivalentSubject, .wrongNonce] {
            try await withDB { f in
                let flow = try await self.start(f); await f.idp.setMode(mode)
                let response = try await self.callback(f, flow: flow)
                XCTAssertTrue(response.headers.first(name: .location)?.contains("reauth=failed") == true)
                XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
                let users = try await User.query(on: f.app.db).count(), sessions = try await Session.query(on: f.app.db).count()
                let pending = try await AuthenticationChallenge.query(on: f.app.db).filter(\.$tokenHash == f.tokens.hash(flow.state)).count()
                XCTAssertEqual(users, 1); XCTAssertEqual(sessions, 1); XCTAssertEqual(pending, 0)
                let failures = try await AuditEvent.query(on: f.app.db).filter(\.$action == "account.sso.reauthentication.failed").count(); XCTAssertEqual(failures, 1)
            }
        }
    }

    func testRevocationBeforeCallbackStopsBeforeTokenExchange() async throws {
        for variant in ["disabled", "revision", "membership"] {
            try await withDB { f in
                let flow = try await self.start(f)
                if variant == "disabled" { f.config.enabled = false; f.config.enforced = false; try await f.config.update(on: f.app.db) }
                if variant == "revision" { f.config.revision = UUID(); try await f.config.update(on: f.app.db) }
                if variant == "membership" { try await Membership.query(on: f.app.db).filter(\.$user.$id == f.user.requireID()).delete() }
                let response = try await self.callback(f, flow: flow); XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
                let calls = await f.idp.tokenCalls(), pending = try await AuthenticationChallenge.query(on: f.app.db).filter(\.$tokenHash == f.tokens.hash(flow.state)).count()
                let failures = try await AuditEvent.query(on: f.app.db).filter(\.$action == "account.sso.reauthentication.failed").count()
                XCTAssertEqual(calls, 0); XCTAssertEqual(pending, 0); XCTAssertEqual(failures, 1)
            }
        }
    }

    func testConfigurationCanChangeDuringTokenExchangeAndInvalidatesCompletion() async throws {
        try await withDB { f in
            let member = try await Membership.query(on: f.app.db).filter(\.$user.$id == f.user.requireID()).first()
            let owner = try XCTUnwrap(member); owner.role = .owner; try await owner.update(on: f.app.db)
            let flow = try await self.start(f)
            let host = self.host, origin = self.origin
            await f.idp.hook {
                let updated = try await f.app.sendRequest(.PUT, "api/orgs/\(try f.org.requireID())/sso", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: host); req.headers.replaceOrAdd(name: .origin, value: origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: f.session)]; req.addCSRF(hasher: f.tokens)
                    try req.content.encode(ConfigUpdate(protocolName: "oidc", issuer: "https://idp.example.test", clientID: "registry",
                        discoveryURL: "https://idp.example.test/discovery", enabled: true, enforced: true, allowedDomains: ["example.test"]))
                })
                XCTAssertEqual(updated.status, .ok)
            }
            let response = try await self.callback(f, flow: flow)
            XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
            XCTAssertTrue(response.headers.first(name: .location)?.contains("reauth=failed") == true)
        }
    }

    func testSAMLPostOnlyStagesResultAndRequiresCurrentSessionOnGET() async throws {
        for wrongSession in [false, true] {
            try await withDB(kind: "saml") { f in
                let flow = try await self.start(f), assertion = try await f.idp.saml(requestID: XCTUnwrap(flow.requestID))
                let response = try await f.app.sendRequest(.POST, "api/sso/saml/acs", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: "https://idp.example.test")
                    req.headers.cookie = [AccountCredentialController.Cookie.bindingName(production: false): .init(string: flow.browser)]
                    try req.content.encode(["SAMLResponse": assertion.base64EncodedString(), "RelayState": flow.state], as: .urlEncodedForm)
                })
                XCTAssertEqual(response.status, .seeOther); XCTAssertEqual(response.headers.first(name: .location), self.origin + "/api/account/reauth/sso/saml/complete")
                XCTAssertNil(self.cookie(SessionCookie.name, response.headers)); XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
                let pending = try XCTUnwrap(self.cookie("swr_account_sso_result", response.headers))
                var session = f.session
                if wrongSession { let other = f.tokens.generate(); try await Session(userID: f.user.requireID(), tokenHash: other.hash, expiresAt: f.app.socialLoginClock().addingTimeInterval(3600)).create(on: f.app.db); session = other.plaintext }
                let completed = try await f.app.sendRequest(.GET, "api/account/reauth/sso/saml/complete", beforeRequest: { req async in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.cookie = [SessionCookie.name: .init(string: session), AccountCredentialController.Cookie.bindingName(production: false): .init(string: flow.browser), "swr_account_sso_result": .init(string: pending)]
                })
                XCTAssertEqual(completed.status, .seeOther)
                XCTAssertEqual(self.cookie(AccountCredentialController.Cookie.proofName(production: false), completed.headers) != nil, !wrongSession)
                let resultRows = try await AuthenticationChallenge.query(on: f.app.db).filter(\.$purpose == AccountChallengePurpose.ssoResult.rawValue).count(); XCTAssertEqual(resultRows, 0)
            }
        }
    }

    func testAccountStatusDescribesUsableMethodsWithoutExposingIdentitySecrets() async throws {
        try await withDB { f in
            f.user.passwordHash = try await BcryptPasswordHasher(cost: 4).hash("fixture-password"); try await f.user.update(on: f.app.db)
            for relyingParty in [self.host, "app.fixture.invalid"] {
                let key = UserPasskey(); key.$user.id = try f.user.requireID(); key.credentialID = UUID().uuidString
                key.relyingPartyID = relyingParty; key.publicKey = Data([1]); key.signCount = 0; key.name = relyingParty; key.createdAt = f.app.socialLoginClock()
                try await key.create(on: f.app.db)
            }
            func status() async throws -> [String: Any] {
                let response = try await f.app.sendRequest(.GET, "api/account", beforeRequest: { req async in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.cookie = [SessionCookie.name: .init(string: f.session)]
                })
                XCTAssertEqual(response.status, .ok); XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
            }
            let member = try await status(), connections = try XCTUnwrap(member["ssoConnections"] as? [[String: Any]])
            XCTAssertEqual(member["userID"] as? String, try f.user.requireID().uuidString)
            XCTAssertEqual(member["ssoEnforced"] as? Bool, true); XCTAssertEqual(member["emergencyMethodsRequired"] as? Bool, false)
            XCTAssertEqual(member["passwordReauthenticationAllowed"] as? Bool, false)
            XCTAssertEqual(connections.count, 1); XCTAssertEqual(connections.first?["reauthenticationAllowed"] as? Bool, true)
            XCTAssertEqual(Set(try XCTUnwrap(connections.first).keys), ["id", "organizationName", "reauthenticationAllowed"])
            XCTAssertNil(member["passwordHash"]); XCTAssertNil(member["subject"]); XCTAssertNil(member["issuer"])
            XCTAssertTrue((member["availableProviders"] as? [String])?.isEmpty == true)
            XCTAssertTrue((member["connections"] as? [[String: Any]])?.isEmpty == true)
            let memberRow = try await Membership.query(on: f.app.db).filter(\.$user.$id == f.user.requireID()).first()
            let membership = try XCTUnwrap(memberRow)
            membership.role = .owner; try await membership.update(on: f.app.db)
            let owner = try await status()
            XCTAssertEqual(owner["emergencyMethodsRequired"] as? Bool, true)
            XCTAssertEqual(owner["passwordReauthenticationAllowed"] as? Bool, false, "Owner emergency verification still needs an enrolled authenticator")
            f.config.enabled = false; f.config.enforced = false; try await f.config.update(on: f.app.db)
            let disabled = try await status(), keys = try XCTUnwrap(disabled["passkeys"] as? [[String: Any]])
            XCTAssertEqual(disabled["ssoEnforced"] as? Bool, false); XCTAssertEqual(disabled["emergencyMethodsRequired"] as? Bool, false)
            XCTAssertEqual(disabled["passwordReauthenticationAllowed"] as? Bool, true)
            XCTAssertEqual((disabled["ssoConnections"] as? [[String: Any]])?.first?["reauthenticationAllowed"] as? Bool, false)
            XCTAssertEqual(keys.count, 2)
            XCTAssertEqual(keys.first(where: { $0["name"] as? String == self.host })?["reauthenticationAllowed"] as? Bool, true)
            XCTAssertEqual(keys.first(where: { $0["name"] as? String == "app.fixture.invalid" })?["reauthenticationAllowed"] as? Bool, false)
            let otherOwner = User(email: "owner@example.test", name: "Other owner"); try await otherOwner.create(on: f.app.db)
            try await Membership(userID: otherOwner.requireID(), organizationID: f.org.requireID(), role: .owner).create(on: f.app.db)
            try await FluentOrgStore(database: f.app.db).removeMember(org: f.org.requireID(), caller: otherOwner.requireID(), targetUserID: f.user.requireID())
            let removed = try await status(), previous = try XCTUnwrap((removed["ssoConnections"] as? [[String: Any]])?.first)
            XCTAssertNil(previous["organizationName"] as? String, "A retained identity must not disclose a former organization's current name")
            XCTAssertEqual(previous["reauthenticationAllowed"] as? Bool, false)
        }
    }

    func testProofStatusChecksTheExactActionAndLiveSourceWithoutConsumingOrExtendingProof() async throws {
        try await withDB { f in
            let flow = try await self.start(f), response = try await self.callback(f, flow: flow)
            let proof = try XCTUnwrap(self.cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
            let originalRow = try await AuthenticationChallenge.query(on: f.app.db).filter(\.$tokenHash == f.tokens.hash(proof)).first()
            let original = try XCTUnwrap(originalRow)
            func status(_ intent: AccountCredentialController.Intent) async throws -> XCTHTTPResponse {
                try await f.app.sendRequest(.POST, "api/account/reauth/status", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                    req.headers.cookie = [SessionCookie.name: .init(string: f.session),
                        AccountCredentialController.Cookie.proofName(production: false): .init(string: proof),
                        AccountCredentialController.Cookie.bindingName(production: false): .init(string: flow.browser)]
                    req.addCSRF(hasher: f.tokens); try req.content.encode(intent)
                })
            }
            for _ in 0..<2 {
                let ready = try await status(flow.intent); XCTAssertEqual(ready.status, .ok)
                let publicReady = try ready.content.decode(AccountCredentialController.Ready.self)
                XCTAssertEqual(publicReady.expiresAt, original.expiresAt)
                XCTAssertNil(self.cookie(SessionCookie.name, ready.headers)); XCTAssertNil(self.cookie(AccountCredentialController.Cookie.proofName(production: false), ready.headers))
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(ready.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(Set(body.keys), ["intentID", "expiresAt"]); XCTAssertEqual(body["intentID"] as? String, flow.intent.id.uuidString)
            }
            let otherIntent = AccountCredentialController.Intent(id: UUID(), kind: .setPassword, target: nil, locale: "en")
            let otherAction = AccountCredentialController.Intent(id: flow.intent.id, kind: .removePassword, target: nil, locale: "en")
            let wrongIntent = try await status(otherIntent), wrongAction = try await status(otherAction)
            XCTAssertEqual(wrongIntent.status, .forbidden); XCTAssertEqual(wrongAction.status, .forbidden)
            f.config.revision = UUID(); try await f.config.update(on: f.app.db)
            let revoked = try await status(flow.intent); XCTAssertEqual(revoked.status, .forbidden)
            let currentRow = try await AuthenticationChallenge.find(original.requireID(), on: f.app.db), current = try XCTUnwrap(currentRow)
            XCTAssertEqual(current.expiresAt, original.expiresAt); XCTAssertEqual(current.context, original.context); XCTAssertEqual(current.attempts, 0)
        }
    }

    private func additionProof(_ f: Fixture, mode: String, kind: AccountCredentialController.Kind) async throws -> AdditionProof {
        let memberRow = try await Membership.query(on: f.app.db).filter(\.$user.$id == f.user.requireID()).first()
        let member = try XCTUnwrap(memberRow); member.role = mode == "member-sso" ? .member : .owner; try await member.update(on: f.app.db)
        let intent = AccountCredentialController.Intent(id: UUID(), kind: kind, target: kind == .link ? "google" : nil, locale: "en")
        f.app.socialLoginClients[.google] = try SocialLoginClient(provider: .google, clientID: "fixture-google", secret: "fixture-secret", tokens: f.tokens)
        let response: XCTHTTPResponse, browser: String
        if mode == "owner-password" {
            let secret = TOTP.newSecret(), now = f.app.socialLoginClock()
            f.user.passwordHash = try await BcryptPasswordHasher(cost: 4).hash("current-addition-password"); try await f.user.update(on: f.app.db)
            let factor = UserTOTP(); factor.$user.id = try f.user.requireID(); factor.encryptedSecret = try f.tokens.sealTOTP(secret, userID: f.user.requireID()); factor.confirmedAt = now; try await factor.create(on: f.app.db)
            response = try await f.app.sendRequest(.POST, "api/account/reauth/password", beforeRequest: { req async throws in
                req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                req.headers.cookie = [SessionCookie.name: .init(string: f.session)]; req.addCSRF(hasher: f.tokens)
                try req.content.encode(AccountCredentialController.PasswordProof(intent: intent, currentPassword: "current-addition-password", code: TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30)), recoveryCode: nil))
            })
            browser = try XCTUnwrap(cookie(AccountCredentialController.Cookie.bindingName(production: false), response.headers))
        } else {
            let flow = try await start(f, intent: intent); response = try await callback(f, flow: flow); browser = flow.browser
        }
        let proof = try XCTUnwrap(cookie(AccountCredentialController.Cookie.proofName(production: false), response.headers))
        return AdditionProof(intent: intent, proof: proof, browser: browser)
    }

    func testForcedSSOMemberAndOwnerCanStartSocialLinkAfterAllowedReauthentication() async throws {
        for mode in ["member-sso", "owner-sso", "owner-password"] {
            try await withDB { f in
                let proved = try await self.additionProof(f, mode: mode, kind: .link)
                let response = try await f.app.sendRequest(.POST, "api/account/connections/google/start", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                    req.headers.cookie = [SessionCookie.name: .init(string: f.session), "swr_account_proof": .init(string: proved.proof), "swr_account_binding": .init(string: proved.browser)]
                    req.addCSRF(hasher: f.tokens); try req.content.encode(proved.intent)
                })
                XCTAssertEqual(response.status, .ok, mode)
                let links = try await SocialIdentity.query(on: f.app.db).count(); XCTAssertEqual(links, 0, "Starting provider verification must not install an identity")
                if response.status == .ok {
                    let value = try response.content.decode(SocialLoginController.Authorization.self)
                    XCTAssertEqual(URLComponents(string: value.authorizationURL)?.host, "accounts.google.com")
                    XCTAssertFalse(value.authorizationURL.contains(proved.proof)); XCTAssertTrue(response.headers[.setCookie].isEmpty)
                }
            }
        }
    }

    func testForcedSSOMemberAndOwnerCanRegisterPasskeyAfterAllowedReauthenticationWithoutBypassingPolicy() async throws {
        for mode in ["member-sso", "owner-sso", "owner-password"] {
            try await withDB { f in
                let proved = try await self.additionProof(f, mode: mode, kind: .registerPasskey)
                let options = try await f.app.sendRequest(.POST, "api/account/passkeys/options", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                    req.headers.cookie = [SessionCookie.name: .init(string: f.session), "swr_account_proof": .init(string: proved.proof), "swr_account_binding": .init(string: proved.browser)]
                    req.addCSRF(hasher: f.tokens); try req.content.encode(proved.intent)
                })
                XCTAssertEqual(options.status, .ok, mode)
                guard options.status == .ok else { return }
                let data = try options.content.decode(PasskeyController.RegistrationOptions.self)
                let credentialID = Data(("forced-addition-" + mode).utf8)
                let signingKey = P256.Signing.PrivateKey()
                let credential = try PasskeyRealmFixture.registration(key: signingKey, credentialID: credentialID, challenge: data.challenge, origin: URL(string: self.origin)!)
                let created = try await f.app.sendRequest(.POST, "api/account/passkeys", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try f.user.requireID().uuidString)
                    req.headers.cookie = [SessionCookie.name: .init(string: f.session), "swr_account_proof": .init(string: proved.proof), "swr_account_binding": .init(string: proved.browser)]
                    req.addCSRF(hasher: f.tokens); try req.content.encode(KeyRegistration(intentID: proved.intent.id, name: "Forced SSO key", credential: credential.credential))
                })
                XCTAssertEqual(created.status, .created, mode)
                let saved = try await UserPasskey.query(on: f.app.db).filter(\.$credentialID == PasskeyController.base64(credentialID)).first()
                let key = try XCTUnwrap(saved)
                let store = AccountActionProofStore(database: f.app.db, tokens: f.tokens, policy: .init(relyingPartyID: self.host, socialRevisions: f.app.socialLoginClients.mapValues { $0.revision }))
                let allowed = try await store.sourceIsUsable(.passkey(id: key.requireID(), relyingPartyID: key.relyingPartyID, revision: AccountActionProofStore.passkeyRevision(key, tokens: f.tokens)), user: f.user, on: f.app.db, now: f.app.socialLoginClock())
                XCTAssertFalse(allowed, "Registration must not make local passkeys bypass enforced SSO")
                let loginOptions = try await f.app.sendRequest(.POST, "api/auth/passkey/options", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.addCSRF(hasher: f.tokens); try req.content.encode([String: String]())
                })
                let challenge = try loginOptions.content.decode(PasskeyController.AuthenticationOptions.self).challenge
                let browser = try XCTUnwrap(self.cookie("swr_passkey", loginOptions.headers))
                let assertion = try PasskeyRealmFixture.assertion(key: signingKey, credentialID: credentialID, challenge: challenge, origin: URL(string: self.origin)!, counter: 1)
                let login = try await f.app.sendRequest(.POST, "api/auth/passkey", beforeRequest: { req async throws in
                    req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = ["swr_passkey": .init(string: browser)]; req.addCSRF(hasher: f.tokens); try req.content.encode(assertion)
                })
                XCTAssertEqual(login.status, .unauthorized); XCTAssertNil(self.cookie(SessionCookie.name, login.headers))
            }
        }
    }
}
