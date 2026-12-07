import Foundation

public struct ReleasePolicyEvaluation: Codable, Sendable {
    public enum Decision: String, Codable, Sendable { case allow, observe, warn }

    public let decision: Decision
    public let evaluatedAt: Date

    public static func recorded(in detail: String?, archiveSHA256: String) -> Self? {
        struct Recorded: Decodable {
            let decision: Decision
            let evaluatedAt: Date
            let archiveSHA256: String
        }

        guard let detail, let record = try? JSONDecoder().decode(Recorded.self, from: Data(detail.utf8)),
              record.archiveSHA256 == archiveSHA256 else { return nil }
        return .init(decision: record.decision, evaluatedAt: record.evaluatedAt)
    }
}

public enum ReleasePublishAuthorization: String, Codable, Sendable {
    case registryToken
    case serviceAccount
    case trustedPublisher
}

public struct ReleaseEvidenceSummary: Sendable {
    public let publishAuthorization: ReleasePublishAuthorization?
    public let provenanceVerified: Bool
    public let sbomLinked: Bool
    public let policyEvaluation: ReleasePolicyEvaluation?

    public init(publishAuthorization: ReleasePublishAuthorization?, provenanceVerified: Bool, sbomLinked: Bool,
                policyEvaluation: ReleasePolicyEvaluation?) {
        self.publishAuthorization = publishAuthorization
        self.provenanceVerified = provenanceVerified
        self.sbomLinked = sbomLinked
        self.policyEvaluation = policyEvaluation
    }
}
