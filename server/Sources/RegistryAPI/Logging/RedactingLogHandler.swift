import Foundation
import Vapor
import RegistryCore

/// The final boundary also covers framework, DB, and storage-client logs.
public struct RedactingLogHandler: LogHandler {
    private var output: any LogHandler
    private let redactor: LogRedactor
    public var metadataProvider: Logger.MetadataProvider?

    public init(output: any LogHandler, redactor: LogRedactor = .init()) {
        self.output = output
        self.redactor = redactor
        metadataProvider = output.metadataProvider
        self.output.metadataProvider = nil
        self.output.metadata = sanitized(output.metadata)
    }

    public var logLevel: Logger.Level {
        get { output.logLevel }
        set { output.logLevel = newValue }
    }

    public var metadata: Logger.Metadata {
        get { output.metadata }
        set { output.metadata = sanitized(newValue) }
    }

    public subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { output[metadataKey: redactor.redact(key)] }
        set { output[metadataKey: redactor.redact(key)] = newValue.map { sanitized($0, key: key) } }
    }

    public func log(event: LogEvent) {
        var safe = event
        safe.message = .init(stringLiteral: redactor.redact(event.message.description))
        safe.error = event.error.map { RedactedLogError(description: redactor.redact(String(reflecting: $0))) }
        var values = metadataProvider?.get() ?? [:]
        values.merge(event.metadata ?? [:]) { _, eventValue in eventValue }
        safe.metadata = sanitized(values)
        safe.source = redactor.redact(event.source)
        safe.file = redactor.redact(event.file)
        safe.function = redactor.redact(event.function)
        output.log(event: safe)
    }

    private func sanitized(_ values: Logger.Metadata) -> Logger.Metadata {
        values.reduce(into: [:]) { result, entry in
            result[redactor.redact(entry.key)] = sanitized(entry.value, key: entry.key)
        }
    }

    private func sanitized(_ value: Logger.Metadata.Value, key: String = "") -> Logger.Metadata.Value {
        if LogRedactor.isSensitiveKey(key) { return .string(LogRedactor.replacement) }
        switch value {
        case let .dictionary(values): return .dictionary(sanitized(values))
        case let .array(values): return .array(values.map { sanitized($0) })
        default: return .string(redactor.redact(value.description))
        }
    }
}

private struct RedactedLogError: Error, CustomStringConvertible {
    let description: String
}

public enum RegistryLogging {
    static func redactor(environment: [String: String]) -> LogRedactor {
        var secrets = environment.compactMap { key, value -> String? in
            guard !key.hasSuffix("_FILE"),
                  LogRedactor.isSensitiveKey(key) || ["DATABASE_URL", "REDIS_URL"].contains(key)
            else { return nil }
            return value
        }
        // Only read files consumed by this application; their consumers retain fail-closed validation.
        // shortcut: file discovery covers current secretEnv consumers; extend this list when adding one.
        for key in ["DATABASE_URL", "TOKEN_HASH_PEPPER", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY", "SES_ACCESS_KEY_ID", "SES_SECRET_ACCESS_KEY", "SMTP_PASSWORD", "TOSS_SECRET_KEY", "TOSS_WEBHOOK_SECURITY_KEY", "SIGNING_CA_KEY", "SOCIAL_GITHUB_CLIENT_SECRET", "SOCIAL_GOOGLE_CLIENT_SECRET"] where environment[key + "_FILE"] != nil {
            if let value = try? secretEnv(key, environment: environment) { secrets.append(value) }
        }
        return LogRedactor(secrets: secrets)
    }

    static func handler(label: String, level: Logger.Level, redactor: LogRedactor) -> RedactingLogHandler {
        var output = StreamLogHandler.standardError(label: redactor.redact(label))
        output.logLevel = level
        return RedactingLogHandler(output: output, redactor: redactor)
    }

    /// Call once, before constructing the first Application.
    public static func bootstrap(environment: Environment) async throws {
        // Vapor loads dotenv during Application.make; capture its secrets before creating that logger.
        let dotenvLogger = Logger(label: "registry-dotenv") { label in
            handler(label: label, level: .info, redactor: .init())
        }
        await DotEnvFile.load(for: environment, fileio: .init(threadPool: .singleton), logger: dotenvLogger)
        let environment = ProcessInfo.processInfo.environment
        let redactor = Self.redactor(environment: environment)
        let level = Logger.Level(rawValue: environment["LOG_LEVEL"] ?? "info") ?? .info
        LoggingSystem.bootstrap { label in
            handler(label: label, level: level, redactor: redactor)
        }
    }
}
