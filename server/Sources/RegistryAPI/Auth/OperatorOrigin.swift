import Foundation

struct OperatorOrigin: Sendable {
    let origin: String
    let authority: String
    let relyingPartyID: String
    private let defaultPortAuthority: String?

    init(_ raw: String, production: Bool) throws {
        let validated = try RegistryBaseURL.validated(raw, requireHTTPS: production)
        guard let url = URL(string: validated), let host = url.host?.lowercased(),
              let scheme = url.scheme else { throw Failure.configuration }
        if scheme == "http", !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) {
            throw Failure.configuration
        }
        let bracketed = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let defaultPort = scheme == "https" ? 443 : 80
        let port: Int? = url.port.flatMap { $0 == defaultPort ? nil : $0 }
        authority = bracketed + (port.map { ":\($0)" } ?? "")
        origin = "\(scheme)://\(authority)"
        relyingPartyID = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        defaultPortAuthority = port == nil ? "\(bracketed):\(defaultPort)" : nil
    }

    func allows(hosts: [String], origins: [String], requiresOrigin: Bool) -> Bool {
        guard hosts.count == 1, origins.count <= 1 else { return false }
        let host = hosts[0].lowercased()
        guard host == authority || host == defaultPortAuthority else { return false }
        guard let supplied = origins.first else { return !requiresOrigin }
        return supplied == origin
    }

    enum Failure: Error { case configuration }
}
