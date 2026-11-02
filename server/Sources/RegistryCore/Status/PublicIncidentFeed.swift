import Foundation

public enum PublicIncidentFeedError: Error, Equatable, Sendable {
    case tooLarge
    case invalidFeed
}

/// Validated public data only. Publication approval/evidence remains a separate GitHub workflow.
public struct PublicIncidentFeed: Encodable, Equatable, Sendable {
    public static let maximumBytes = 4 * 1024 * 1024
    public static let maximumRecords = 256
    public static let maximumUpdates = 256
    public static let maximumTitleLength = 256
    public static let maximumTextLength = 4096

    public enum Severity: String, Codable, Sendable {
        case degraded
        case partialOutage = "partial-outage"
        case majorOutage = "major-outage"
    }

    public enum Status: String, Codable, Sendable {
        case identified, investigating, monitoring, resolved
    }

    public enum Component: String, Codable, Hashable, Sendable {
        case packageDownloads = "package-downloads"
        case cdn
    }

    public struct Text: Codable, Equatable, Sendable {
        public let ko: String
        public let en: String
        public let ja: String
    }

    public struct Update: Codable, Equatable, Sendable {
        public let at: String
        public let status: Status
        public let text: Text
    }

    public struct Incident: Encodable, Equatable, Sendable {
        public let id: String
        public let title: Text
        public let severity: Severity
        public let affected: [Component]
        public let startedAt: String
        public let resolvedAt: String?
        public let updates: [Update]
        public let rootCause: Text?
        public let prevention: Text?
    }

    public let incidents: [Incident]

    private init(incidents: [Incident]) { self.incidents = incidents }

    private struct Instant: Comparable {
        let seconds: Int64
        let nanoseconds: Int
        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.seconds == rhs.seconds ? lhs.nanoseconds < rhs.nanoseconds : lhs.seconds < rhs.seconds
        }
    }

    private struct Payload: Decodable { let incidents: [RawIncident] }
    private struct RawIncident: Decodable {
        let id: String
        let title: Text
        let severity: Severity
        let affected: [Component]
        let startedAt: String
        let resolvedAt: String?
        let updates: [Update]
        let rootCause: Text?
        let prevention: Text?
    }

    public static func parse(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw PublicIncidentFeedError.tooLarge }
        let payload: Payload
        do { payload = try JSONDecoder().decode(Payload.self, from: data) }
        catch { throw PublicIncidentFeedError.invalidFeed }
        guard payload.incidents.count <= maximumRecords else { throw PublicIncidentFeedError.invalidFeed }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        plain.timeZone = TimeZone(secondsFromGMT: 0)
        let timestamp = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt](?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,9})?(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])\z"#
        func instant(_ raw: String) throws -> Instant {
            guard raw.utf8.count <= 35, raw.range(of: timestamp, options: .regularExpression) != nil else {
                throw PublicIncidentFeedError.invalidFeed
            }
            let canonical = raw.uppercased()
            let zoneLength = canonical.hasSuffix("Z") ? 1 : 6
            let whole = String(canonical.prefix(19)) + String(canonical.suffix(zoneLength))
            let fraction = canonical.dropFirst(19).dropLast(zoneLength)
            let digits = fraction.isEmpty ? "" : String(fraction.dropFirst())
            guard let day = plain.date(from: String(canonical.prefix(10)) + "T00:00:00Z"),
                  plain.string(from: day).prefix(10) == canonical.prefix(10),
                  let date = plain.date(from: whole), date.timeIntervalSince1970.isFinite,
                  let nanos = Int(digits + String(repeating: "0", count: 9 - digits.count))
            else { throw PublicIncidentFeedError.invalidFeed }
            // Foundation date formatting rounds submilliseconds; compare the fractional digits exactly.
            return Instant(seconds: Int64(date.timeIntervalSince1970), nanoseconds: nanos)
        }
        func validText(_ value: Text, limit: Int) -> Bool {
            [value.ko, value.en, value.ja].allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.unicodeScalars.count <= limit
            }
        }

        var ids = Set<String>()
        let incidents = try payload.incidents.map { record in
            let bytes = Array(record.id.utf8)
            func alphanumeric(_ byte: UInt8) -> Bool { (97...122).contains(byte) || (48...57).contains(byte) }
            guard let first = bytes.first, bytes.count <= 64, alphanumeric(first),
                  bytes.allSatisfy({ alphanumeric($0) || $0 == 45 }), ids.insert(record.id).inserted,
                  validText(record.title, limit: maximumTitleLength), !record.affected.isEmpty,
                  Set(record.affected).count == record.affected.count,
                  !record.updates.isEmpty, record.updates.count <= maximumUpdates,
                  record.rootCause.map({ validText($0, limit: maximumTextLength) }) ?? true,
                  record.prevention.map({ validText($0, limit: maximumTextLength) }) ?? true
            else { throw PublicIncidentFeedError.invalidFeed }

            let start = try instant(record.startedAt)
            let resolution = try record.resolvedAt.map(instant)
            if let resolution, resolution < start { throw PublicIncidentFeedError.invalidFeed }
            var previous = start
            for update in record.updates {
                let at = try instant(update.at)
                guard at >= previous, resolution.map({ at <= $0 }) ?? true,
                      validText(update.text, limit: maximumTextLength) else { throw PublicIncidentFeedError.invalidFeed }
                previous = at
            }
            // The final timeline event determines current resolution; earlier events remain history.
            if let resolution {
                guard record.updates.last?.status == .resolved, previous == resolution else { throw PublicIncidentFeedError.invalidFeed }
            } else if record.updates.last?.status == .resolved { throw PublicIncidentFeedError.invalidFeed }

            return Incident(id: record.id, title: record.title, severity: record.severity, affected: record.affected,
                            startedAt: record.startedAt, resolvedAt: record.resolvedAt, updates: record.updates,
                            rootCause: record.rootCause, prevention: record.prevention)
        }
        return Self(incidents: incidents)
    }
}
