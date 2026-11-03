import Fluent
import RegistryCore
import Vapor

/// Local server administration only; never register this operation as an HTTP route.
/// Returns the existing single-use recovery link after its hash and audit have committed.
public func administratorPasswordReset(_ app: Application, email: String, appOrigin: String) async throws -> URL {
    let email = EmailNormalization.normalize(email)
    guard EmailNormalization.isValid(email), let tokens = app.tokenHasher else {
        throw Abort(.unprocessableEntity, reason: "Invalid email or missing token configuration")
    }
    let links = try AccountActionLinks(appOrigin: appOrigin, production: app.environment == .production)
    guard let user = try await User.query(on: app.db).filter(\.$email == email).first() else {
        throw Abort(.notFound, reason: "Account not found")
    }
    let token = tokens.generate()
    let link = try links.url(purpose: .passwordReset, locale: "ko", token: token.plaintext)
    try await FluentAccountActionStore(database: app.db).issue(
        userID: try user.requireID(), purpose: .passwordReset,
        tokenHash: token.hash, targetEmail: email)
    return link
}
