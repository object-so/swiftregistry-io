import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

extension SSOController {
    func samlURLs(_ req: Request) throws -> (entityID: String, acs: String) {
        guard let raw = req.application.registryBaseURL ?? Environment.get("REGISTRY_BASE_URL") else { throw Self.denied(req) }
        let entityID = try RegistryBaseURL.validated(raw, requireHTTPS: true).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // ACS lives on the dashboard host, not the SwiftPM registry host.
        let (origin, _) = try PasskeyController().configuration(req)
        _ = try OIDCIdentity.httpsURL(origin)
        return (entityID, origin + "/api/sso/saml/acs")
    }
    func samlStart(_ req: Request, org: Organization, config: OrganizationSSO) async throws -> Response {
        guard let tokens = req.application.tokenHasher, let pem = config.idpCertificatePEM else { throw Self.denied(req) }
        _ = try SAMLIdentity.pinnedKey(pem, now: Date())
        let urls = try samlURLs(req), state = tokens.generate(), binding = tokens.generate()
        let requestID = "_" + UUID().uuidString
        let destination = try samlAuthorizationURL(config, req: req, requestID: requestID, state: state.plaintext, urls: urls, forceAuthn: false, now: Date())
        let attempt = SSOAttempt()
        attempt.$organization.id = try org.requireID(); attempt.revision = config.revision
        attempt.stateHash = state.hash; attempt.bindingHash = binding.hash; attempt.nonce = requestID
        attempt.verifier = try sealLoginContext(req, organizationID: org.requireID(), protocolName: "saml", verifier: "saml")
        attempt.expiresAt = Date().addingTimeInterval(600)
        let db = try BillingController.database(req)
        try await SSOAttempt.query(on: db).filter(\.$expiresAt < Date()).delete()
        try await attempt.create(on: db)
        let response = req.redirect(to: destination, redirectType: .normal)
        response.cookies["swr_saml"] = .init(string: binding.plaintext, maxAge: 600, path: "/api/sso/saml", isSecure: true, isHTTPOnly: true, sameSite: .some(.none))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }
    func samlAuthorizationURL(_ config: OrganizationSSO, req: Request, requestID: String, state: String,
                              urls: (entityID: String, acs: String), forceAuthn: Bool, now: Date) throws -> String {
        let force = forceAuthn ? " ForceAuthn=\"true\"" : ""
        let xml = """
        <samlp:AuthnRequest xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol" xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion" ID="\(SAMLIdentity.escape(requestID, attribute: true))" Version="2.0"\(force) IssueInstant="\(ISO8601DateFormatter().string(from: now))" Destination="\(SAMLIdentity.escape(config.discoveryURL, attribute: true))" AssertionConsumerServiceURL="\(SAMLIdentity.escape(urls.acs, attribute: true))" ProtocolBinding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST"><saml:Issuer>\(SAMLIdentity.escape(urls.entityID))</saml:Issuer></samlp:AuthnRequest>
        """
        // A single uncompressed RFC1951 DEFLATE block (BFINAL=1, BTYPE=00).
        // Redirect binding requires raw DEFLATE, without a zlib/gzip envelope.
        let input = Data(xml.utf8)
        guard input.count <= 65_535 else { throw Self.denied(req) }
        let length = UInt16(input.count), complement = ~length
        let deflated = Data([1, UInt8(length & 255), UInt8(length >> 8), UInt8(complement & 255), UInt8(complement >> 8)]) + input
        _ = try OIDCIdentity.httpsURL(config.discoveryURL)
        guard var url = URLComponents(string: config.discoveryURL), !(url.queryItems ?? []).contains(where: { ["SAMLRequest", "SAMLResponse", "RelayState", "SigAlg", "Signature"].contains($0.name) }) else { throw Self.denied(req) }
        url.queryItems = (url.queryItems ?? []) + [URLQueryItem(name: "SAMLRequest", value: deflated.base64EncodedString()), URLQueryItem(name: "RelayState", value: state)]
        guard let destination = url.string else { throw Self.denied(req) }
        return destination
    }
    /// Commit single-use state consumption before parsing or signature validation.
    func consumeSAMLAttempt(_ req: Request, state: String, binding: String) async throws -> SSOAttempt? {
        guard let tokens = req.application.tokenHasher else { throw Self.denied(req) }
        return try await BillingController.database(req).transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw Self.denied(req) }
            let hash = tokens.hash(state)
            try await sql.raw("SELECT id FROM sso_attempts WHERE state_hash = \(bind: hash) FOR UPDATE").run()
            guard let row = try await SSOAttempt.query(on: tx).filter(\.$stateHash == hash).first(),
                  TokenHasher.constantTimeEquals(row.bindingHash, tokens.hash(binding)) else { return nil }
            try await row.delete(on: tx)
            return row.expiresAt > Date() && row.nonce.hasPrefix("_") ? row : nil
        }
    }
    func samlACS(_ req: Request) async throws -> Response {
        if let response = try await AccountSSOProofController().samlCallbackIfPresent(req) { return response }
        struct Form: Decodable { let SAMLResponse: String; let RelayState: String }
        do {
            guard req.headers.contentType == .urlEncodedForm,
                  let form = try? req.content.decode(Form.self), form.RelayState.count <= 256,
                  form.SAMLResponse.utf8.count <= 349_528,
                  let binding = req.cookies["swr_saml"]?.string,
                  let attempt = try await consumeSAMLAttempt(req, state: form.RelayState, binding: binding),
                  let bytes = Data(base64Encoded: form.SAMLResponse), bytes.count <= 262_144 else { throw Self.denied(req) }
            let db = try BillingController.database(req)
            guard let config = try await OrganizationSSO.query(on: db).filter(\.$organization.$id == attempt.$organization.id).first(),
                  config.enabled, config.protocolName == "saml", config.revision == attempt.revision,
                  let pem = config.idpCertificatePEM else { throw Self.denied(req) }
            try await Self.entitlement(attempt.$organization.id, on: db, path: req.url.path)
            let context = try openLoginContext(req, attempt: attempt, protocolName: "saml")
            let urls = try samlURLs(req)
            let identity = try SAMLIdentity.verify(bytes, certificatePEM: pem, issuer: config.issuer, acs: urls.acs,
                entityID: urls.entityID, requestID: attempt.nonce, allowedDomains: config.allowedDomains, now: Date())
            let response = try await finish(req, attempt: attempt, config: config, email: identity.email, subject: identity.sub,
                returnTo: context.returnTo, locale: context.locale)
            response.cookies["swr_saml"] = .init(string: "", maxAge: 0, path: "/api/sso/saml", isSecure: true, isHTTPOnly: true, sameSite: .some(.none))
            return response
        } catch { throw Self.denied(req) }
    }
}
