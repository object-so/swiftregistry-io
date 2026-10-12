import Foundation
import RegistryTestSupport
import Testing
@testable import RegistryCore

@Suite("패키지 CMS 분리 서명 검증")
struct PackageSignatureVerifierTests {
    @Test("유효한 서명과 CMS 안의 중간 CA로 서명자를 확정한다", arguments: [false, true])
    func valid(intermediate: Bool) async throws {
        let chain = try PackageSignatureTestCertificates(intermediate: intermediate)
        let result = try await verify(chain, signature: chain.sign([1, 2, 3]))
        #expect(result.isAccepted)
        #expect(result.signer == chain.signer)
        #expect(result.diagnostic.severity == .ok)
    }

    @Test("데이터 불일치·잘못된 루트·형식·깨진 CMS·첨부 서명을 거부한다")
    func rejectsInvalidSignatures() async throws {
        let chain = try PackageSignatureTestCertificates()
        let signature = try chain.sign([1, 2, 3])
        #expect(try await verify(chain, signature: signature, data: [3, 2, 1]).decision == .invalidSignature)
        #expect(try await verify(chain, signature: signature, roots: [PackageSignatureTestCertificates().root]).decision == .invalidChain)
        #expect(try await verify(chain, signature: signature, format: "cms-2.0.0").decision == .unsupportedFormat)
        #expect(try await verify(chain, signature: [0, 255]).decision == .invalidSignature)
        #expect(try await verify(chain, signature: chain.sign([1, 2, 3], detached: false)).decision == .invalidSignature)
    }

    @Test("CMS 가 선언한 다이제스트가 SHA-256 이 아니면 거부한다 — 진단이 다이제스트를 가리킨다")
    func rejectsNonSHA256Digests() async throws {
        let chain = try PackageSignatureTestCertificates()
        var signature = try chain.sign([1, 2, 3])
        // SHA-256 의 OID(2.16.840.1.101.3.4.2.1)는 DER 로 06 09 60 86 48 01 65 03 04 02 01 이다. 처음 나오는 것이
        // SignedData.digestAlgorithms 의 항목이다 — 마지막 바이트를 02(SHA-384)로 바꾼다.
        let sha256: [UInt8] = [0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]
        let start = try #require(signature.indices.first { signature[$0...].starts(with: sha256) })
        signature[start + sha256.count - 1] = 0x02
        let result = try await verify(chain, signature: signature)
        #expect(result.decision == .invalidSignature)
        #expect(result.diagnostic.title.contains("SHA-256"))
    }

    @Test("키 단위 폐기·차단 상태를 적용한다", arguments: [SigningCertificateStatus.revoked, .blocked])
    func rejectsKeyStatus(status: SigningCertificateStatus) async throws {
        let chain = try PackageSignatureTestCertificates()
        let result = try await verify(chain, signature: chain.sign([1, 2, 3]), status: status)
        #expect(!result.isAccepted)
        #expect(result.certificateDecision == (status == .revoked ? .revoked : .blocked))
        #expect(result.signer?.publicKeyFingerprint == chain.signer.publicKeyFingerprint)
    }

    @Test("만료와 코드 서명 용도를 기존 인증서 판정으로 거부한다")
    func rejectsCertificates() async throws {
        let chain = try PackageSignatureTestCertificates(intermediate: true)
        let expired = try await verify(chain, signature: chain.sign([1, 2, 3]), time: PackageSignatureTestCertificates.time.addingTimeInterval(101))
        #expect(expired.certificateDecision == .expired)
        #expect(!expired.isAccepted)
        let plain = try PackageSignatureTestCertificates(codeSigning: false)
        let unsuitable = try await verify(plain, signature: plain.sign([1, 2, 3]))
        #expect(unsuitable.certificateDecision == .notCodeSigningCertificate)
        #expect(!unsuitable.isAccepted)
    }

    private func verify(_ chain: PackageSignatureTestCertificates, signature: [UInt8], data: [UInt8] = [1, 2, 3],
                        roots: [TrustRoot]? = nil, format: String = "cms-1.0.0", status: SigningCertificateStatus = .active,
                        time: Date = PackageSignatureTestCertificates.time) async throws -> PackageSignatureVerificationResult {
        try await PackageSignatureVerifier().verify(format: format, signatureBytes: signature, dataBytes: data,
            trustRoots: roots ?? [chain.root], statusOf: { key in
                #expect(key == chain.signer.publicKeyFingerprint)
                return status
            }, validationTime: time, expiryWarningInterval: 0)
    }
}
