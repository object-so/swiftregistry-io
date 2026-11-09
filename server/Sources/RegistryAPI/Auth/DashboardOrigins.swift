import Foundation

/// Origin URLs are validated by the transport configuration before construction.
struct DashboardOrigins: Sendable {
    enum Failure: Error { case configuration, unknownHost, legacyExpired, legacyRegistration }

    let primary: URL
    let legacy: URL?
    let legacyUntil: Date?

    init(primary: URL, legacy: URL? = nil, legacyUntil: Date? = nil) throws {
        guard let host = primary.host, (legacy == nil) == (legacyUntil == nil),
              legacyUntil.map({ $0.timeIntervalSince1970.isFinite }) ?? true else { throw Failure.configuration }
        if let legacy {
            guard let oldHost = legacy.host, oldHost.lowercased() != host.lowercased() else { throw Failure.configuration }
        }
        self.primary = primary
        self.legacy = legacy
        self.legacyUntil = legacyUntil
    }

    func isLegacy(host: String?) -> Bool {
        legacy.map { Self.matches(host: host, origin: $0) } ?? false
    }

    static func parseDeadline(_ raw: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: raw), formatter.string(from: date) == raw else { throw Failure.configuration }
        return date
    }

    func usesLegacyHostname(host: String?) -> Bool {
        guard let host, var expected = legacy?.host?.lowercased() else { return false }
        if expected.contains(":"), !expected.hasPrefix("[") { expected = "[\(expected)]" }
        return host.lowercased() == expected || host.lowercased().hasPrefix(expected + ":")
    }

    func isLegacyOrigin(_ value: String?) -> Bool {
        guard let value, let legacy, let scheme = legacy.scheme else { return false }
        let prefix = scheme.lowercased() + "://"
        guard value.lowercased().hasPrefix(prefix) else { return false }
        return Self.matches(host: String(value.dropFirst(prefix.count)), origin: legacy)
    }

    func allowsLegacyOrigin(_ value: String?, path: String) -> Bool {
        value == nil || isLegacyOrigin(value) || path == "/api/sso/callback" || path == "/api/sso/saml/acs"
    }

    func select(host: String?, registering: Bool = false, now: Date = Date()) throws -> URL {
        guard let legacy else { return primary }
        if Self.matches(host: host, origin: primary) { return primary }
        guard isLegacy(host: host) else { throw Failure.unknownHost }
        guard active(at: now) else { throw Failure.legacyExpired }
        guard !registering else { throw Failure.legacyRegistration }
        return legacy
    }

    func allowsLegacyRequest(method: String, path: String, now: Date = Date()) -> Bool {
        guard active(at: now) else { return false }
        if method == "OPTIONS" {
            return allowsLegacyRequest(method: "GET", path: path, now: now)
                || allowsLegacyRequest(method: "POST", path: path, now: now)
        }
        if method == "GET" || method == "HEAD" { return Self.readPaths.contains(path) }
        guard method == "POST" else { return false }
        if Self.confirmPaths.contains(path) { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 6 && parts[0].isEmpty && parts[1] == "api" && parts[2] == "orgs"
            && parts[3].count == 36 && UUID(uuidString: String(parts[3])) != nil
            && parts[4] == "billing" && parts[5] == "authorize"
    }

    private func active(at now: Date) -> Bool {
        guard let legacyUntil, now.timeIntervalSince1970.isFinite else { return false }
        return now < legacyUntil
    }

    private static func matches(host: String?, origin: URL) -> Bool {
        guard let host, var expected = origin.host?.lowercased() else { return false }
        if expected.contains(":"), !expected.hasPrefix("[") { expected = "[\(expected)]" }
        let standardPort = origin.scheme == "https" ? 443 : 80
        let port = origin.port ?? standardPort
        return host.lowercased() == expected + ":" + String(port)
            || (port == standardPort && host.lowercased() == expected)
    }

    private static let readPaths: Set<String> = [
        "/api/auth/csrf", "/api/auth/me", "/api/auth/capabilities", "/api/auth/email-verification", "/api/sso/callback",
    ]
    private static let confirmPaths: Set<String> = [
        "/api/auth/login", "/api/auth/login/totp", "/api/auth/passkey/options", "/api/auth/passkey", "/api/auth/logout",
        "/api/auth/password-reset/request", "/api/auth/password-reset/confirm",
        "/api/auth/email-verification/request", "/api/auth/email-verification/confirm",
        "/api/invitations/accept", "/api/sso/saml/acs",
    ]
}
