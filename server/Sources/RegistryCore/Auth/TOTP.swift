import Crypto
import Foundation

/// RFC 6238, HMAC-SHA1, 30-second steps. Enrollment and login use six digits.
public enum TOTP {
    public static func code(secret: Data, step: Int64, digits: Int = 6) -> String {
        precondition(step >= 0 && (digits == 6 || digits == 8))
        var counter = UInt64(step).bigEndian
        let message = withUnsafeBytes(of: &counter) { Data($0) }
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: secret)))
        let offset = Int(mac[mac.count - 1] & 15)
        let value = mac[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } & 0x7fff_ffff
        return String(format: "%0*u", digits, value % (digits == 6 ? 1_000_000 : 100_000_000))
    }

    public static func matchingStep(code: String, secret: Data, now: Date, lastUsedStep: Int64?) -> Int64? {
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }),
              now.timeIntervalSince1970.isFinite, now.timeIntervalSince1970 >= 30 else { return nil }
        let rawStep = floor(now.timeIntervalSince1970 / 30)
        guard rawStep < Double(Int64.max - 1) else { return nil }
        let step = Int64(rawStep)
        // A future-window match advances the replay floor too.
        return [step, step - 1, step + 1].first {
            $0 > (lastUsedStep ?? -1) && TokenHasher.constantTimeEquals(code, Self.code(secret: secret, step: $0))
        }
    }

    public static func newSecret() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func base32(_ data: Data) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var accumulator = 0, bits = 0, output = ""
        for byte in data {
            accumulator = (accumulator << 8) | Int(byte)
            bits += 8
            while bits >= 5 { bits -= 5; output.append(alphabet[(accumulator >> bits) & 31]) }
            accumulator &= (1 << bits) - 1
        }
        if bits > 0 { output.append(alphabet[(accumulator << (5 - bits)) & 31]) }
        return output
    }
}
