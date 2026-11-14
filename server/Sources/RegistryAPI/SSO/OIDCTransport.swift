import AsyncHTTPClient
import Foundation
import NIOCore
import NIOPosix
import RegistryCore
import Vapor

struct OIDCDiscovery: Codable, Sendable {
    let issuer: String
    let authorization_endpoint: String
    let token_endpoint: String
    let jwks_uri: String
    let response_types_supported: [String]
    let code_challenge_methods_supported: [String]
    var token_endpoint_auth_methods_supported: [String]? = nil
}
struct OIDCJWKS: Codable, Sendable { let keys: [OIDCJWK] }

/// Injected by tests; production never follows redirects or uses request-supplied trust roots.
struct OIDCTransport: Sendable {
    let send: @Sendable (String, [String: String]?, String?) async throws -> Data
    static func live(allowedAuthorities: Set<String>, localCACertificate: String? = nil,
                     additionalHeaders: [String: String] = [:],
                     resolve: @escaping @Sendable (String, NIODeadline) async throws -> [String]) -> Self {
        Self { url, form, authorization in
            let parsed = try OIDCIdentity.httpsURL(url)
            guard let host = parsed.host, allowedAuthorities.contains(host.lowercased() + ":" + String(parsed.port ?? 443)) else { throw OIDCFailure.invalidURL }
            var configuration: HTTPClient.Configuration
            // Non-production Keycloak proof only: loopback IdP with a file trust root (never set in production).
            if let localCACertificate, ["127.0.0.1", "localhost", "::1"].contains(host) {
                configuration = HTTPClient.Configuration()
                configuration.tlsConfiguration = .makeClientConfiguration()
                configuration.tlsConfiguration?.trustRoots = .file(localCACertificate)
            } else {
                let address = try await publicAddress(host: host, resolve: resolve)
                configuration = try JFrogConnectionProbe.connectionConfiguration(host: host, address: address, proxyURL: nil)
            }
            configuration.redirectConfiguration = .disallow
            configuration.timeout = .init(connect: .seconds(5), read: .seconds(5))
            // 플랫폼과 관계없이 NIOSSL을 쓴다(macOS Network.framework는 파일 신뢰 루트를 처리하지 못한다).
            let client = HTTPClient(eventLoopGroup: MultiThreadedEventLoopGroup.singleton, configuration: configuration)
            do {
                var request = HTTPClientRequest(url: url)
                for (name, value) in additionalHeaders { request.headers.add(name: name, value: value) }
                if let authorization { request.headers.add(name: "Authorization", value: authorization) }
                if let form {
                    request.method = .POST
                    request.headers.add(name: "Content-Type", value: "application/x-www-form-urlencoded")
                    request.body = .bytes(Data(Self.form(form).utf8))
                }
                let response = try await client.execute(request, deadline: .now() + .seconds(5))
                let bytes = try await response.body.collect(upTo: 1_048_576)
                guard response.status == .ok else { throw OIDCFailure.invalidIdentity }
                try await client.shutdown()
                return Data(bytes.readableBytesView)
            } catch {
                try? await client.shutdown()
                throw OIDCFailure.invalidIdentity
            }
        }
    }
    static func publicAddress(host: String, resolve: @Sendable (String, NIODeadline) async throws -> [String]) async throws -> String {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard JFrogIntegration.isPublicHost(host) else { throw OIDCFailure.invalidURL }
        let addresses = try await resolve(host, .now() + .seconds(5))
        guard !addresses.isEmpty, addresses.allSatisfy(JFrogConnectionProbe.isPublicAddress) else { throw OIDCFailure.invalidURL }
        return addresses[0]
    }
    static func component(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)!
    }
    static func form(_ values: [String: String]) -> String {
        values.sorted { $0.key < $1.key }.map { component($0.key) + "=" + component($0.value) }.joined(separator: "&")
    }
    static func basic(clientID: String, secret: String) -> String {
        "Basic " + Data((component(clientID) + ":" + component(secret)).utf8).base64EncodedString()
    }
}
private struct SSOCallbackKey: StorageKey { typealias Value = String }
private struct OIDCTransportKey: StorageKey { typealias Value = OIDCTransport }
extension Application {
    var ssoCallbackOverride: String? {
        get { storage[SSOCallbackKey.self] }
        set { storage[SSOCallbackKey.self] = newValue }
    }
    var oidcTransport: OIDCTransport {
        get {
            storage[OIDCTransportKey.self] ?? .live(allowedAuthorities: Set((Environment.get("SSO_IDP_AUTHORITIES") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }), localCACertificate: environment == .production ? nil : Environment.get("SSO_LOCAL_CA_CERTIFICATE"), resolve: JFrogConnectionProbe.live(self).resolve)
        }
        set { storage[OIDCTransportKey.self] = newValue }
    }
}
