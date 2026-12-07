import Foundation

/// Verifies a GitHub Actions identity against one approved publishing registration.
public struct GitHubTrustedPublishing: Codable, Sendable {
    public struct ReusableWorkflow: Codable, Sendable {
        public let reference: String
        public let revision: String

        public init(reference: String, revision: String) {
            self.reference = reference
            self.revision = revision
        }
    }

    public struct Verified: Sendable {
        public let tokenID: String
        public let expiresAt: Date
    }

    public static let issuer = "https://token.actions.githubusercontent.com"
    public static let keysURL = "https://token.actions.githubusercontent.com/.well-known/jwks"

    public let audience: String
    public let subject: String
    public let repositoryID: String
    public let repositoryOwnerID: String
    public let workflowRef: String
    public let ref: String
    public let refType: String
    public let event: String
    public let environment: String?
    public let runnerEnvironment: String
    public let reusableWorkflow: ReusableWorkflow?

    public init(audience: String, subject: String, repositoryID: String, repositoryOwnerID: String, workflowRef: String,
                ref: String, refType: String, event: String, environment: String?, runnerEnvironment: String,
                reusableWorkflow: ReusableWorkflow? = nil) {
        self.audience = audience
        self.subject = subject
        self.repositoryID = repositoryID
        self.repositoryOwnerID = repositoryOwnerID
        self.workflowRef = workflowRef
        self.ref = ref
        self.refType = refType
        self.event = event
        self.environment = environment
        self.runnerEnvironment = runnerEnvironment
        self.reusableWorkflow = reusableWorkflow
    }

    private struct Claims: Decodable {
        let iss: String
        let aud: String
        let sub: String
        let jti: String
        let iat: Double
        let nbf: Double
        let exp: Double
        let repository_id: String
        let repository_owner_id: String
        let workflow_ref: String
        let ref: String
        let ref_type: String
        let event_name: String
        let environment: String?
        let runner_environment: String
        let job_workflow_ref: String?
        let job_workflow_sha: String?
    }

    public func validateRegistration() throws {
        // PR-triggered jobs are excluded even if their subject names the registered repository.
        guard ["push", "workflow_dispatch"].contains(event), (1...512).contains(audience.utf8.count), (1...512).contains(subject.utf8.count),
              Self.validID(repositoryID), Self.validID(repositoryOwnerID), (1...1024).contains(workflowRef.utf8.count),
              (refType == "branch" && ref.hasPrefix("refs/heads/") && ref.utf8.count > 11) ||
              (refType == "tag" && ref.hasPrefix("refs/tags/") && ref.utf8.count > 10),
              ["github-hosted", "self-hosted"].contains(runnerEnvironment),
              environment.map({ (1...256).contains($0.utf8.count) }) ?? true else { throw OIDCFailure.invalidIdentity }
        if let reusableWorkflow {
            guard (1...1024).contains(reusableWorkflow.reference.utf8.count), Self.validRevision(reusableWorkflow.revision) else {
                throw OIDCFailure.invalidIdentity
            }
        }
    }

    /// Bounded header read for key selection only; this does not authenticate the token.
    public static func signingKeyID(_ token: String) throws -> String {
        try OIDCIdentity.signingKeyID(token, algorithm: "RS256")
    }

    /// The caller must obtain keys from keysURL and atomically consume tokenID before issuing any credential.
    public func verify(_ token: String, keys: [OIDCJWK], now: Date, oldestIssuedAt: Date) throws -> Verified {
        try validateRegistration()
        guard oldestIssuedAt <= now else { throw OIDCFailure.invalidIdentity }

        let payload = try OIDCIdentity.verifiedPayload(token, keys: keys, algorithms: ["RS256"])
        let c = try JSONDecoder().decode(Claims.self, from: payload)
        let time = now.timeIntervalSince1970
        let bindings = [
            (c.iss, Self.issuer), (c.aud, audience), (c.sub, subject), (c.repository_id, repositoryID),
            (c.repository_owner_id, repositoryOwnerID), (c.workflow_ref, workflowRef), (c.ref, ref),
            (c.ref_type, refType), (c.event_name, event), (c.runner_environment, runnerEnvironment),
        ]
        guard bindings.allSatisfy({ TokenHasher.constantTimeEquals($0.0, $0.1) }),
              Self.matches(c.environment, environment), (1...256).contains(c.jti.utf8.count),
              c.iat.isFinite, c.nbf.isFinite, c.exp.isFinite, c.iat <= time, c.nbf <= time,
              c.iat >= oldestIssuedAt.timeIntervalSince1970, c.exp > time, c.exp > c.iat, c.exp > c.nbf else {
            throw OIDCFailure.invalidIdentity
        }
        if let reusable = reusableWorkflow {
            guard !reusable.reference.isEmpty, Self.validRevision(reusable.revision),
                  Self.matches(c.job_workflow_ref, reusable.reference),
                  Self.matches(c.job_workflow_sha, reusable.revision) else { throw OIDCFailure.invalidIdentity }
        } else if let job = c.job_workflow_ref {
            guard TokenHasher.constantTimeEquals(job, workflowRef) else { throw OIDCFailure.invalidIdentity }
        } else if c.job_workflow_sha != nil {
            throw OIDCFailure.invalidIdentity
        }
        return Verified(tokenID: c.jti, expiresAt: Date(timeIntervalSince1970: c.exp))
    }

    private static func matches(_ claim: String?, _ expected: String?) -> Bool {
        switch (claim, expected) {
        case let (.some(claim), .some(expected)): TokenHasher.constantTimeEquals(claim, expected)
        case (nil, nil): true
        default: false
        }
    }

    private static func validID(_ value: String) -> Bool {
        (1...20).contains(value.utf8.count) && value.utf8.first != 48 &&
            value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func validRevision(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
