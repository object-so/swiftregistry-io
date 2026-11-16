import FluentKit

public struct AddAuthenticationChallengeContext: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(AuthenticationChallenge.schema)
            .field("context", .data).update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AuthenticationChallenge.schema)
            .deleteField("context").update()
    }
}
