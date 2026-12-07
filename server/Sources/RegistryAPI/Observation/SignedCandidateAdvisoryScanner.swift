import Crypto
import Foundation
import RegistryCore

/// An offline export from an operator-approved scanner, distinct from GitHub publishing identity.
struct SignedCandidateAdvisoryScanner: CandidateAdvisoryScanning {
    enum Failure: Error { case invalidConfiguration, invalidSnapshot }

    private static let maximumPayload = 8 * 1_048_576
    private static let maximumEnvelope = 12 * 1_048_576
    static let signingPrefix = Data("swiftregistry-osv-snapshot-v1\0".utf8)

    let file: URL
    let key: P256.Signing.PublicKey
    var now: @Sendable () -> Date = { Date() }

    init(file: URL, publicKey: Data) throws {
        guard file.isFileURL, let key = try? P256.Signing.PublicKey(x963Representation: publicKey)
        else { throw Failure.invalidConfiguration }
        self.file = file
        self.key = key
    }

    func scan(packageURLs: [String]) async throws -> CandidateAdvisorySnapshot {
        guard (1...1000).contains(packageURLs.count) else { throw Failure.invalidSnapshot }
        let bytes = try Self.read(file, maximum: Self.maximumEnvelope)
        guard let envelope = try? JSONValue.parse(bytes, rejectDuplicateKeys: true).objectValue,
              Set(envelope.keys) == ["payload", "signature"],
              let body = envelope["payload"]?.stringValue, let payload = Data(base64Encoded: body),
              (1...Self.maximumPayload).contains(payload.count),
              let encodedSignature = envelope["signature"]?.stringValue, encodedSignature.utf8.count <= 104,
              let signatureBytes = Data(base64Encoded: encodedSignature),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: signatureBytes),
              key.isValidSignature(signature, for: Self.signingPrefix + payload),
              let content = try? JSONValue.parse(payload, rejectDuplicateKeys: true).objectValue,
              Set(content.keys) == ["version", "dataUpdatedAt", "expiresAt", "databaseSHA256", "results"],
              content["version"]?.intValue == 1,
              let updated = content["dataUpdatedAt"]?.stringValue.flatMap(Self.parseDate),
              let expires = content["expiresAt"]?.stringValue.flatMap(Self.parseDate),
              let digest = content["databaseSHA256"]?.stringValue, digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let results = content["results"]?.objectValue, results.count <= 100_000
        else { throw Failure.invalidSnapshot }
        let at = now()
        guard updated <= at, expires > at else { throw Failure.invalidSnapshot }

        var coverage = true
        var identifiers = Set<String>()
        for purl in packageURLs {
            guard let entry = results[purl] else { coverage = false; continue }
            guard let values = entry.arrayValue, values.count <= 10_000 else { throw Failure.invalidSnapshot }
            for value in values {
                guard let id = value.stringValue, (1...200).contains(id.utf8.count),
                      id.utf8.allSatisfy({ $0 == 45 || $0 == 95 || (48...57).contains($0) ||
                          (65...90).contains($0) || (97...122).contains($0) })
                else { throw Failure.invalidSnapshot }
                identifiers.insert(id)
                guard identifiers.count <= 10_000 else { throw Failure.invalidSnapshot }
            }
        }
        return .init(identifiers: identifiers, dataUpdatedAt: updated, databaseSHA256: digest, validUntil: expires, coverageComplete: coverage)
    }

    static func configured(snapshotPath: String?, keyPath: String?) throws -> Self? {
        let snapshot = snapshotPath.flatMap { $0.isEmpty ? nil : $0 }
        let key = keyPath.flatMap { $0.isEmpty ? nil : $0 }
        if snapshot == nil && key == nil { return nil }
        guard let snapshot, let key, snapshot.hasPrefix("/"), key.hasPrefix("/"),
              let rawKey = String(data: try read(URL(fileURLWithPath: key), maximum: 256), encoding: .utf8),
              let decodedKey = Data(base64Encoded: rawKey.trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw Failure.invalidConfiguration }
        return try Self(file: URL(fileURLWithPath: snapshot), publicKey: decodedKey)
    }

    private static func parseDate(_ value: String) -> Date? {
        if let exact = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) { return exact }
        return try? Date.ISO8601FormatStyle().parse(value)
    }

    private static func read(_ file: URL, maximum: Int) throws -> Data {
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Failure.invalidSnapshot }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: maximum + 1), (1...maximum).contains(bytes.count)
        else { throw Failure.invalidSnapshot }
        return bytes
    }
}
