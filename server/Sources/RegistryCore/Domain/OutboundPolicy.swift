import Foundation

public enum OutboundPolicy {
    /// Unset/explicit false preserves existing behavior; misspelled enabled values fail closed.
    public static func noOutbound(_ value: String?) -> Bool {
        guard let value else { return false }
        return !["", "0", "false"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
