import Vapor

struct SigningStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any SigningManaging
}

extension Application {
    var signingStoreFactory: (@Sendable (Request) -> any SigningManaging)? {
        get { storage[SigningStoreFactoryKey.self] }
        set { storage[SigningStoreFactoryKey.self] = newValue }
    }
}

func configureSigningStore(_ app: Application, validation: SigningValidation = .init()) {
    app.signingStoreFactory = { FluentSigningStore(database: $0.db, validation: validation, clientIP: AuthGuard.clientIP($0)) }
}
