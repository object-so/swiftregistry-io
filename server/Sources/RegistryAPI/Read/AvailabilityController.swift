import Vapor

/// SE-0536 capability 선언의 단일 설정 지점.
struct RegistryCapabilities: Content, StorageKey {
    typealias Value = RegistryCapabilities

    var capabilities: [String: [String: String]] = ["search": [:]]
}

extension Application {
    var registryCapabilities: RegistryCapabilities {
        get { storage[RegistryCapabilities.self] ?? RegistryCapabilities() }
        set { storage[RegistryCapabilities.self] = newValue }
    }
}

struct AvailabilityController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.get("availability") { req async throws -> Response in
            let response = try RegistryResponseFactory.json(req.application.registryCapabilities)
            response.headers.replaceOrAdd(name: .cacheControl, value: ReadCachePolicy.publicMutable)
            return response
        }
    }
}
