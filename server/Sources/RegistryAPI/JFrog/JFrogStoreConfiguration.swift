import Vapor

struct JFrogStoreFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any JFrogManaging
}
struct JFrogProbeKey: StorageKey { typealias Value = any JFrogConnectionProbing }

extension Application {
    var jfrogStoreFactory: (@Sendable (Request) -> any JFrogManaging)? {
        get { storage[JFrogStoreFactoryKey.self] }
        set { storage[JFrogStoreFactoryKey.self] = newValue }
    }
    var jfrogProbe: (any JFrogConnectionProbing)? {
        get { storage[JFrogProbeKey.self] }
        set { storage[JFrogProbeKey.self] = newValue }
    }
}

func configureJFrogStore(_ app: Application) {
    app.jfrogStoreFactory = { FluentJFrogStore(database: $0.db, clientIP: AuthGuard.clientIP($0)) }
    app.jfrogProbe = JFrogConnectionProbe.live(app)
}
