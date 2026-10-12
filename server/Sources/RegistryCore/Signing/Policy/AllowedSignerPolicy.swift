/// 패키지별 정책은 검증을 통과한 서명자의 공개키만 비교한다.
public struct AllowedSignerPolicy: Sendable, Equatable {
    public enum Enforcement: String, Codable, Sendable { case warn, reject }
    public let requireSignature: Bool
    public let allowedSigners: Set<String>
    public let enforcement: Enforcement

    public init(requireSignature: Bool, allowedSigners: Set<String>, enforcement: Enforcement) {
        self.requireSignature = requireSignature
        self.allowedSigners = allowedSigners
        self.enforcement = enforcement
    }
}

public enum SigningPolicyReason: String, Codable, Sendable {
    case unsigned
    case signerNotAllowed

    public var detail: String {
        switch self {
        case .unsigned: "이 패키지는 서명이 필수입니다."
        case .signerNotAllowed: "이 서명자는 패키지의 허용 서명자 정책을 충족하지 않습니다."
        }
    }
}

public enum SigningPolicyEvaluation: Sendable, Equatable {
    case allow
    case warn(SigningPolicyReason)
    case reject(SigningPolicyReason)
}

public enum AllowedSignerPolicyEvaluator {
    /// 체인·용도·폐기 상태는 선행 서명 검증기가 판정한다.
    public static func evaluate(_ policy: AllowedSignerPolicy?, signer: SigningCertificate?) -> SigningPolicyEvaluation {
        guard let policy else { return .allow }
        let reason: SigningPolicyReason
        if signer == nil, policy.requireSignature {
            reason = .unsigned
        } else if let signer, !policy.allowedSigners.isEmpty, !policy.allowedSigners.contains(signer.publicKeyFingerprint) {
            reason = .signerNotAllowed
        } else { return .allow }
        return policy.enforcement == .warn ? .warn(reason) : .reject(reason)
    }
}
