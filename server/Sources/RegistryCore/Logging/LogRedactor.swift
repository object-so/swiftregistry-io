import Foundation

/// Sanitizes telemetry copies; never mutate an authentication credential or HTTP response.
public struct LogRedactor: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "LogRedactor([REDACTED])" }
    public var debugDescription: String { description }
    public static let replacement = "[REDACTED]"
    private let secrets: [String]

    public init(secrets: [String] = []) {
        self.secrets = secrets.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }

    public static func isSensitiveKey(_ key: String) -> Bool {
        let key = key.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["authorization", "cookie", "token", "password", "secret", "pepper", "privatekey",
                "accesskey", "apikey", "billingkey", "authkey", "webhooksecuritykey", "credential", "signature", "hashinput"].contains { key.contains($0) }
    }

    public func redact(_ text: String) -> String {
        redact(text, patterns: Self.logPatterns)
    }

    /// Audit records retain public signer/checksum digests; labelled hashes and known secrets remain masked.
    public func redactAuditPayload(_ text: String) -> String {
        redact(text, patterns: Self.patterns)
    }

    public func containsCredentialMaterial(_ text: String) -> Bool {
        redact(text, patterns: Self.credentialPatterns) != text
    }

    private func redact(_ text: String, patterns: [NSRegularExpression]) -> String {
        var result = text
        for secret in secrets {
            result = result.replacingOccurrences(of: secret, with: Self.replacement)
        }
        // Decode escapes once for detection, never log the decoded input instead of the original.
        if let decoded = result.removingPercentEncoding, decoded != result,
           (secrets.contains(where: { decoded.contains($0) }) || patterns.contains(where: { $0.firstMatch(in: decoded, range: NSRange(decoded.startIndex..., in: decoded)) != nil })) {
            return Self.replacement
        }
        for pattern in patterns {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: Self.replacement)
        }
        return result
    }

    private static let digestPattern = try! NSRegularExpression(pattern: #"(?i)\b[a-f0-9]{64}\b"#)

    private static let logPatterns = patterns + [digestPattern]

    private static let patterns = credentialPatterns + [try! NSRegularExpression(pattern: #"[?&][^\s\"<>]*"#)]

    private static let credentialPatterns: [NSRegularExpression] = [
        #"(?is)-----BEGIN [^-]*PRIVATE KEY-----.*?(?:-----END [^-]*PRIVATE KEY-----|$)"#,
        #"(?i)\bswr_[A-Za-z0-9_-]+"#,
        #"\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}"#,
        #"(?i)\b(?:bearer|basic)\s+[^\s,;\"<>]+"#,
        #"(?im)(?:authorization|set-cookie|cookie)\s*[\"']?\s*[:=].*$"#,
        #"(?i)(?:billing[_-]?key|auth[_-]?key|password(?:[_-]?hash)?|pepper|token(?:[_-]?hash)?|secret(?:[_-]?access[_-]?key)?|private[_-]?key|access[_-]?key(?:[_-]?id)?|api[_-]?key|x-amz-[a-z0-9-]+|signature(?!\s*["']?\s*[:=]\s*(?:true|false)(?:[;,}\s]|$))|credential)\s*[\"']?\s*[:=]\s*(?:\"[^\"]*\"|'[^']*'|[^\s,;&)]+)"#,
        #"(?i)\b[a-z][a-z0-9+.-]*://[^\s/@]+(?::[^\s/@]*)?@"#,
    ].map { try! NSRegularExpression(pattern: $0) }
}
