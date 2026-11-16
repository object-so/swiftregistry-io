import Foundation

public enum SSOAuthenticationTime {
    public static func verified(_ timestamp: Double, startedAt: Date, now: Date) -> Date? {
        let start = startedAt.timeIntervalSince1970, current = now.timeIntervalSince1970
        guard timestamp.isFinite, start.isFinite, current.isFinite,
              timestamp >= 0, start >= 0, current >= start, current - start < 300,
              timestamp >= start - 30, timestamp > current - 300, timestamp <= current + 30 else { return nil }
        // Clock skew must not extend the action proof beyond the server's current time.
        return Date(timeIntervalSince1970: min(timestamp, current))
    }
}
