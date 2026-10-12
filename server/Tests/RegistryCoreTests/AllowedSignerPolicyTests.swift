import RegistryCore
import RegistryTestSupport
import Testing

struct AllowedSignerPolicyTests {
    @Test func noPolicyAllowsSignedAndUnsigned() throws {
        #expect(AllowedSignerPolicyEvaluator.evaluate(nil, signer: nil) == .allow)
        #expect(AllowedSignerPolicyEvaluator.evaluate(nil, signer: try PackageSignatureTestCertificates().signer) == .allow)
    }

    @Test(arguments: [AllowedSignerPolicy.Enforcement.warn, .reject])
    func requiredUnsigned(enforcement: AllowedSignerPolicy.Enforcement) {
        let policy = AllowedSignerPolicy(requireSignature: true, allowedSigners: [], enforcement: enforcement)
        #expect(AllowedSignerPolicyEvaluator.evaluate(policy, signer: nil) == (enforcement == .warn ? .warn(.unsigned) : .reject(.unsigned)))
    }

    @Test(arguments: [AllowedSignerPolicy.Enforcement.warn, .reject])
    func signerOutsideList(enforcement: AllowedSignerPolicy.Enforcement) throws {
        let signer = try PackageSignatureTestCertificates().signer
        // 인증서 지문은 공개키 지문과 다르다. 정책에 인증서 지문을 넣어도 허용되지 않는다.
        let policy = AllowedSignerPolicy(requireSignature: false, allowedSigners: [signer.fingerprint], enforcement: enforcement)
        #expect(AllowedSignerPolicyEvaluator.evaluate(policy, signer: signer) == (enforcement == .warn ? .warn(.signerNotAllowed) : .reject(.signerNotAllowed)))
    }

    @Test func acceptedCases() throws {
        let signer = try PackageSignatureTestCertificates().signer
        let allowed = AllowedSignerPolicy(requireSignature: true, allowedSigners: [signer.publicKeyFingerprint], enforcement: .reject)
        #expect(AllowedSignerPolicyEvaluator.evaluate(allowed, signer: signer) == .allow)
        let unrestricted = AllowedSignerPolicy(requireSignature: true, allowedSigners: [], enforcement: .reject)
        #expect(AllowedSignerPolicyEvaluator.evaluate(unrestricted, signer: signer) == .allow)
        let optional = AllowedSignerPolicy(requireSignature: false, allowedSigners: [signer.publicKeyFingerprint], enforcement: .reject)
        #expect(AllowedSignerPolicyEvaluator.evaluate(optional, signer: nil) == .allow)
    }
}
