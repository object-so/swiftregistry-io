import RegistryCore
import Vapor

struct SigningPolicyInput: Content, Sendable {
    let requireSignature: Bool
    let enforcement: String
    let allowedSigners: [String]

    func policy() throws -> AllowedSignerPolicy {
        guard let enforcement = AllowedSignerPolicy.Enforcement(rawValue: enforcement) else { throw SigningStoreError.invalidInput }
        guard allowedSigners.count <= 100 else { throw SigningStoreError.limitExceeded }
        do {
            return try AllowedSignerPolicy(requireSignature: requireSignature,
                allowedSigners: Set(allowedSigners.map { try CertificateVerifier.normalizeFingerprint($0) }), enforcement: enforcement)
        } catch { throw SigningStoreError.invalidInput }
    }
    init(_ policy: AllowedSignerPolicy) {
        requireSignature = policy.requireSignature
        enforcement = policy.enforcement.rawValue
        allowedSigners = policy.allowedSigners.sorted()
    }
    init(requireSignature: Bool, enforcement: String, allowedSigners: [String]) {
        self.requireSignature = requireSignature; self.enforcement = enforcement; self.allowedSigners = allowedSigners
    }
    var auditDetail: String { "requireSignature=\(requireSignature);enforcement=\(enforcement);allowedSignersCount=\(allowedSigners.count)" }
}

/// 정책 부재도 명시적인 null 로 반환한다.
struct SigningPolicyResponse: Content, Sendable {
    let policy: SigningPolicyInput?
    init(_ policy: AllowedSignerPolicy?) { self.policy = policy.map { SigningPolicyInput($0) } }
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        if let policy { try values.encode(policy, forKey: .policy) }
        else { try values.encodeNil(forKey: .policy) }
    }
}
