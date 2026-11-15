import Foundation
import RegistryCore
import Vapor

enum SocialIdentityProofVerifier {
    static func verify(_ req: Request, client: SocialLoginClient, code: String,
                       origin: String, verifier: String, nonce: String) async throws -> (email: String, sub: String) {
        let transport = req.application.socialLoginTransport
        let form = ["grant_type": "authorization_code", "client_id": client.clientID, "client_secret": client.secret,
                    "code": code, "redirect_uri": origin + "/api/auth/social/\(client.provider.rawValue)/callback", "code_verifier": verifier]
        let body = try await transport.send(client.provider.tokenEndpoint, form, nil)
        if client.provider == .github {
            struct Token: Decodable { let access_token: String; let token_type: String }
            let token = try JSONDecoder().decode(Token.self, from: body)
            guard token.token_type.lowercased() == "bearer", !token.access_token.isEmpty, token.access_token.utf8.count <= 8192,
                  token.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Abort(.unauthorized) }
            let authorization = "Bearer " + token.access_token
            async let profile = transport.send("https://api.github.com/user", nil, authorization)
            async let emails = transport.send("https://api.github.com/user/emails?per_page=100", nil, authorization)
            return try await GitHubIdentity.profile(profile, emails: emails)
        }
        struct Token: Decodable { let id_token: String }
        let token = try JSONDecoder().decode(Token.self, from: body)
        let keys = try JSONDecoder().decode(OIDCJWKS.self, from: await transport.send("https://www.googleapis.com/oauth2/v3/certs", nil, nil))
        return try GoogleIdentity.verify(token.id_token, keys: keys.keys, clientID: client.clientID, nonce: nonce, now: req.application.socialLoginClock())
    }
}
