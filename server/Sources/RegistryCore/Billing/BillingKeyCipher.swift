import Crypto
import Foundation

public struct BillingKeyCipher: Sendable {
    public enum Failure: Error { case invalidKey, invalidCiphertext }
    private let key: SymmetricKey
    public let keyID: String

    public init(data: Data) throws {
        guard data.count == 32 else { throw Failure.invalidKey }
        key = SymmetricKey(data: data)
        keyID = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// File contains base64 of exactly 32 bytes; raw keys are deliberately unsupported.
    public static func load(path: String? = ProcessInfo.processInfo.environment["BILLING_KEY_ENCRYPTION_KEY_FILE"]) throws -> Self {
        guard let path, let bytes = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let text = String(data: bytes, encoding: .utf8),
              let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw Failure.invalidKey }
        return try Self(data: data)
    }

    public func encrypt(_ plaintext: String) throws -> String {
        let box = try AES.GCM.seal(Data(plaintext.utf8), using: key)
        guard let combined = box.combined else { throw Failure.invalidCiphertext }
        return "v1:\(keyID):\(combined.base64EncodedString())"
    }

    public func decrypt(_ value: String) throws -> String {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "v1", parts[1] == keyID,
              let data = Data(base64Encoded: String(parts[2])) else { throw Failure.invalidCiphertext }
        do {
            let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
            guard let result = String(data: plaintext, encoding: .utf8), !result.isEmpty else { throw Failure.invalidCiphertext }
            return result
        } catch { throw Failure.invalidCiphertext }
    }
}
