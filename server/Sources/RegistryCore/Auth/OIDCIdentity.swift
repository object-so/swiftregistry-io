import Crypto
import _CryptoExtras
import Foundation

public enum OIDCFailure: Error, Sendable { case invalidIdentity, invalidURL }

public struct OIDCJWK: Codable, Sendable {
    public var kty: String
    public var kid: String
    public var alg: String?
    public var use: String?
    public var key_ops: [String]?
    public var n: String?
    public var e: String?
    public var crv: String?
    public var x: String?
    public var y: String?
    public init(kty: String, kid: String, alg: String? = nil, use: String? = nil, key_ops: [String]? = nil,
                n: String? = nil, e: String? = nil, crv: String? = nil, x: String? = nil, y: String? = nil) {
        self.kty = kty; self.kid = kid; self.alg = alg; self.use = use; self.key_ops = key_ops
        self.n = n; self.e = e; self.crv = crv; self.x = x; self.y = y
    }
}

public enum OIDCIdentity {
    public static func base64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decode(_ string: String) throws -> Data {
        guard !string.isEmpty, string.utf8.count <= 65_536,
              string.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              let bytes = Data(base64Encoded: string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - string.count % 4) % 4)),
              base64(bytes) == string else { throw OIDCFailure.invalidIdentity }
        return bytes
    }
    public static func challenge(_ verifier: String) -> String { base64(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    /// Only HTTPS, without credentials/fragments. Redirects must be disabled by the transport.
    public static func httpsURL(_ raw: String) throws -> URL {
        guard raw.utf8.count <= 4096, let c = URLComponents(string: raw), c.scheme == "https", c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.fragment == nil, let url = c.url else { throw OIDCFailure.invalidURL }
        return url
    }
    private struct Header: Decodable { let alg: String; let kid: String; let crit: [String]?; let b64: Bool? }
    private struct Claims: Decodable {
        let iss: String; let sub: String; let aud: [String]; let azp: String?
        let exp: Double; let iat: Double; let nbf: Double?; let nonce: String
        let email: String; let email_verified: Bool
        enum CodingKeys: String, CodingKey { case iss, sub, aud, azp, exp, iat, nbf, nonce, email, email_verified }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            iss = try c.decode(String.self, forKey: .iss); sub = try c.decode(String.self, forKey: .sub)
            if let single = try? c.decode(String.self, forKey: .aud) { aud = [single] }
            else { aud = try c.decode([String].self, forKey: .aud) }
            azp = try c.decodeIfPresent(String.self, forKey: .azp)
            exp = try c.decode(Double.self, forKey: .exp); iat = try c.decode(Double.self, forKey: .iat)
            nbf = try c.decodeIfPresent(Double.self, forKey: .nbf); nonce = try c.decode(String.self, forKey: .nonce)
            // Required Bool decoding rejects missing claims and strings such as "true".
            email = try c.decode(String.self, forKey: .email); email_verified = try c.decode(Bool.self, forKey: .email_verified)
        }
    }
    private static func signedParts(_ token: String, algorithms: Set<String>) throws -> (parts: [String], header: Header) {
        guard token.utf8.count <= 65_536 else { throw OIDCFailure.invalidIdentity }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { throw OIDCFailure.invalidIdentity }
        let header = try JSONDecoder().decode(Header.self, from: decode(parts[0]))
        guard algorithms.contains(header.alg), !header.kid.isEmpty,
              header.crit == nil || header.crit == [], header.b64 == nil || header.b64 == true else { throw OIDCFailure.invalidIdentity }
        return (parts, header)
    }

    static func signingKeyID(_ token: String, algorithm: String) throws -> String {
        try signedParts(token, algorithms: [algorithm]).header.kid
    }

    static func verifiedPayload(_ token: String, keys: [OIDCJWK], algorithms: Set<String>) throws -> Data {
        let (parts, header) = try signedParts(token, algorithms: algorithms)
        let candidates = keys.filter { TokenHasher.constantTimeEquals($0.kid, header.kid) }
        guard candidates.count == 1, let key = candidates.first, key.alg == nil || key.alg == header.alg,
              key.use == nil || key.use == "sig", key.key_ops == nil || key.key_ops!.contains("verify") else { throw OIDCFailure.invalidIdentity }
        let signature = try decode(parts[2]), message = Data((parts[0] + "." + parts[1]).utf8)
        let valid: Bool
        if header.alg == "RS256" {
            guard key.kty == "RSA", let n = key.n, let e = key.e else { throw OIDCFailure.invalidIdentity }
            let modulus = try decode(n), exponent = try decode(e)
            guard (256...1024).contains(modulus.count), (1...8).contains(exponent.count) else { throw OIDCFailure.invalidIdentity }
            let rsa = try _RSA.Signing.PublicKey(n: modulus, e: exponent)
            guard rsa.keySizeInBits >= 2048 else { throw OIDCFailure.invalidIdentity }
            valid = rsa.isValidSignature(.init(rawRepresentation: signature), for: SHA256.hash(data: message), padding: .insecurePKCS1v1_5)
        } else if header.alg == "ES256" {
            guard key.kty == "EC", key.crv == "P-256", let x = key.x, let y = key.y,
                  signature.count == 64 else { throw OIDCFailure.invalidIdentity }
            let xb = try decode(x), yb = try decode(y)
            guard xb.count == 32, yb.count == 32 else { throw OIDCFailure.invalidIdentity }
            let ec = try P256.Signing.PublicKey(x963Representation: Data([4]) + xb + yb)
            valid = ec.isValidSignature(try .init(rawRepresentation: signature), for: message)
        } else { throw OIDCFailure.invalidIdentity }
        guard valid else { throw OIDCFailure.invalidIdentity }
        return try decode(parts[1])
    }

    /// Returns the subject and normalized, verified email only after signature and all identity bindings pass.
    /// Organization SSO supplies its domain allowlist; nil is reserved for a social identity provider.
    public static func verify(_ token: String, keys: [OIDCJWK], issuer: String, clientID: String,
                              nonce: String, allowedDomains: [String]?, now: Date) throws -> (email: String, sub: String) {
        let payload = try verifiedPayload(token, keys: keys, algorithms: ["RS256", "ES256"])
        let claims = try JSONDecoder().decode(Claims.self, from: payload)
        let time = now.timeIntervalSince1970, email = EmailNormalization.normalize(claims.email)
        let authorizedPartyMatches = claims.azp.map { TokenHasher.constantTimeEquals($0, clientID) } ?? false
        // OIDC string comparisons must not apply Unicode normalization.
        guard TokenHasher.constantTimeEquals(claims.iss, issuer), (1...255).contains(claims.sub.count),
              claims.aud.contains(where: { TokenHasher.constantTimeEquals($0, clientID) }),
              claims.aud.count == 1 || authorizedPartyMatches, claims.azp == nil || authorizedPartyMatches,
              claims.exp.isFinite, claims.iat.isFinite, claims.exp > time, claims.iat <= time + 30,
              claims.iat >= time - 600, claims.exp > claims.iat, (claims.nbf ?? 0) <= time,
              TokenHasher.constantTimeEquals(claims.nonce, nonce), claims.email_verified,
              EmailNormalization.isValid(email), let domain = email.split(separator: "@").last,
              (allowedDomains?.contains(String(domain)) ?? true) else { throw OIDCFailure.invalidIdentity }
        return (email: email, sub: claims.sub)
    }

    public static func verifyFresh(_ token: String, keys: [OIDCJWK], issuer: String, clientID: String,
                                   nonce: String, allowedDomains: [String]?, startedAt: Date,
                                   now: Date) throws -> (email: String, sub: String, authenticatedAt: Date) {
        let identity = try verify(token, keys: keys, issuer: issuer, clientID: clientID,
            nonce: nonce, allowedDomains: allowedDomains, now: now)
        struct Authentication: Decodable { let auth_time: Double }
        let payload = token.split(separator: ".", omittingEmptySubsequences: false)[1]
        let claims = try JSONDecoder().decode(Authentication.self, from: decode(String(payload)))
        guard let time = SSOAuthenticationTime.verified(claims.auth_time, startedAt: startedAt, now: now) else { throw OIDCFailure.invalidIdentity }
        return (identity.email, identity.sub, time)
    }
}
