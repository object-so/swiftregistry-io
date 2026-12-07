import Foundation
import RegistryCore
import Vapor

actor GitHubPublishingKeys {
    enum Failure: Error { case unavailable, unknownKey }

    private struct Snapshot {
        let keys: [OIDCJWK]
        let expiresAt: Date
    }

    private let transport: OIDCTransport
    private var snapshot: Snapshot?
    private var inFlight: Task<[OIDCJWK], Error>?
    private var nextRefresh = Date.distantPast

    init(transport: OIDCTransport) { self.transport = transport }

    func keys(for id: String, now: @Sendable () -> Date = { Date() }) async throws -> [OIDCJWK] {
        if let snapshot, snapshot.expiresAt > now(), Self.contains(id, in: snapshot.keys) {
            return snapshot.keys
        }
        let keys: [OIDCJWK]
        if let inFlight {
            keys = try await inFlight.value
        } else {
            guard now() >= nextRefresh else {
                if let snapshot, snapshot.expiresAt > now() { throw Failure.unknownKey }
                throw Failure.unavailable
            }
            // Unverified key IDs must not create one network request each.
            nextRefresh = now().addingTimeInterval(15)
            let transport = transport
            let task = Task<[OIDCJWK], Error> {
                do {
                    let data = try await transport.send(GitHubTrustedPublishing.keysURL, nil, nil)
                    guard data.count <= 1_048_576 else { throw Failure.unavailable }
                    let keys = try JSONDecoder().decode(OIDCJWKS.self, from: data).keys
                    guard (1...64).contains(keys.count) else { throw Failure.unavailable }
                    return keys
                } catch { throw Failure.unavailable }
            }
            inFlight = task
            defer { inFlight = nil }
            keys = try await task.value
            snapshot = Snapshot(keys: keys, expiresAt: now().addingTimeInterval(300))
        }
        guard Self.contains(id, in: keys) else { throw Failure.unknownKey }
        return keys
    }

    private static func contains(_ id: String, in keys: [OIDCJWK]) -> Bool {
        keys.contains { TokenHasher.constantTimeEquals(id, $0.kid) }
    }
}

private struct TrustedPublishingKeysKey: StorageKey { typealias Value = GitHubPublishingKeys }

extension Application {
    var trustedPublishingKeys: GitHubPublishingKeys? {
        get { storage[TrustedPublishingKeysKey.self] }
        set { storage[TrustedPublishingKeysKey.self] = newValue }
    }
}

func configureTrustedPublishing(_ app: Application, enabled: Bool, noOutbound: Bool) {
    guard enabled, !noOutbound else { return }
    let transport = OIDCTransport.live(allowedAuthorities: ["token.actions.githubusercontent.com:443"],
        resolve: JFrogConnectionProbe.live(app).resolve)
    app.trustedPublishingKeys = GitHubPublishingKeys(transport: transport)
}

struct TrustedPublishingController: RouteCollection {
    let keys: GitHubPublishingKeys

    private struct Coordinates: Content {
        let scope: String
        let name: String
        let version: String
    }

    private struct Credential: Content {
        let token: String
        let expiresAt: Date
    }

    func boot(routes: any RoutesBuilder) throws {
        routes.on(.POST, "api", "publish", "trusted", ":registrationID", "exchange",
            body: .collect(maxSize: ByteCount(integerLiteral: 2_048)), use: exchange)
    }

    private func exchange(_ req: Request) async throws -> Response {
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        guard let jwt = req.headers.bearerAuthorization?.token, (1...65_536).contains(jwt.utf8.count),
              let registration = req.parameters.get("registrationID", as: UUID.self) else { throw Abort(.unauthorized) }
        let scope: Scope, name: PackageName, version: SemanticVersion
        do {
            let coordinates = try req.content.decode(Coordinates.self)
            scope = try Scope(coordinates.scope)
            name = try PackageName(coordinates.name)
            version = try SemanticVersion(coordinates.version)
        } catch { throw Abort(.badRequest) }
        let service = TrustedPublishCredentials(database: req.db, tokens: tokens)
        let issued: TrustedPublishCredentials.Issued
        do {
            let keySource = keys
            issued = try await service.issue(registration: registration, jwt: jwt, scope: scope, name: name, version: version) { id in
                try await keySource.keys(for: id)
            }
        } catch GitHubPublishingKeys.Failure.unavailable {
            throw Abort(.serviceUnavailable)
        } catch GitHubPublishingKeys.Failure.unknownKey, is OIDCFailure, is DecodingError,
                TrustedPublishCredentials.Failure.invalidCredential, TrustedPublishingExchange.Failure.alreadyConsumed,
                TrustedPublishingExchange.Failure.expired {
            throw Abort(.unauthorized)
        } catch {
            throw Abort(.serviceUnavailable)
        }
        let response = Response(status: .ok)
        try response.content.encode(Credential(token: issued.plaintext, expiresAt: issued.expiresAt))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
}
