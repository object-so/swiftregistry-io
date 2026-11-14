import Foundation

/// Google user authentication does not grant an organization's SSO or email-domain trust.
public enum GoogleIdentity {
    public static let issuer = "https://accounts.google.com"
    private struct Issuer: Decodable { let iss: String }
    private struct Header: Decodable { let alg: String }

    public static func verify(_ token: String, keys: [OIDCJWK], clientID: String,
                              nonce: String, now: Date) throws -> (email: String, sub: String) {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard token.utf8.count <= 65_536, parts.count == 3, !clientID.isEmpty, !nonce.isEmpty else {
            throw OIDCFailure.invalidIdentity
        }
        let header = try JSONDecoder().decode(Header.self, from: OIDCIdentity.decode(String(parts[0])))
        let claims = try JSONDecoder().decode(Issuer.self, from: OIDCIdentity.decode(String(parts[1])))
        guard header.alg == "RS256", [issuer, "accounts.google.com"].contains(claims.iss) else {
            throw OIDCFailure.invalidIdentity
        }
        // nil is explicit here; organization SSO continues to pass its configured domain allowlist.
        let identity = try OIDCIdentity.verify(token, keys: keys, issuer: claims.iss, clientID: clientID,
                                               nonce: nonce, allowedDomains: nil, now: now)
        guard identity.sub.utf8.count <= 255,
              identity.sub.unicodeScalars.allSatisfy({ (33...126).contains($0.value) }),
              !identity.email.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw OIDCFailure.invalidIdentity
        }
        return identity
    }
}
