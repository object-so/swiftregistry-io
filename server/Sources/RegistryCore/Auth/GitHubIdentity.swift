import Foundation

public enum GitHubIdentityFailure: Error, Sendable { case invalidIdentity }

/// Decode only responses fetched with the exchanged token from GitHub's fixed user endpoints.
public enum GitHubIdentity {
    private struct Profile: Decodable { let id: Int64 }
    private struct Email: Decodable {
        let email: String
        let primary: Bool
        let verified: Bool
    }

    public static func profile(_ profile: Data, emails: Data) throws -> (email: String, sub: String) {
        guard profile.count <= 131_072, emails.count <= 131_072 else { throw GitHubIdentityFailure.invalidIdentity }
        let user = try JSONDecoder().decode(Profile.self, from: profile)
        let addresses = try JSONDecoder().decode([Email].self, from: emails)
        let primary = addresses.filter { $0.primary }
        // Mutable usernames and a public profile email are never account identifiers.
        guard user.id > 0, addresses.count <= 100, primary.count == 1, let selected = primary.first, selected.verified else {
            throw GitHubIdentityFailure.invalidIdentity
        }
        let email = EmailNormalization.normalize(selected.email)
        guard EmailNormalization.isValid(email),
              !email.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw GitHubIdentityFailure.invalidIdentity
        }
        return (email: email, sub: String(user.id))
    }
}
