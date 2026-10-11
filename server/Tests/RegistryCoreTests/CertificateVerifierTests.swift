import Crypto
import Foundation
import SwiftASN1
import Testing
import X509
@testable import RegistryCore

@Suite("서명 인증서 검증")
struct CertificateVerifierTests {
    private let time = Date(timeIntervalSince1970: 1_700_000_000)

    private func chain(leafCodeSigning: Bool = true) throws -> (root: Certificate, intermediate: Certificate, leaf: Certificate) {
        let rootKey = P256.Signing.PrivateKey()
        let intermediateKey = P256.Signing.PrivateKey()
        let leafKey = P256.Signing.PrivateKey()
        let rootName = try DistinguishedName { CommonName("테스트 루트") }
        let intermediateName = try DistinguishedName { CommonName("테스트 중간") }
        let leafName = try DistinguishedName { CommonName("테스트 서명자") }
        func certificate(key: P256.Signing.PrivateKey, issuerKey: P256.Signing.PrivateKey,
                         subject: DistinguishedName, issuer: DistinguishedName, ca: Bool) throws -> Certificate {
            let codeSigning = leafCodeSigning
            return try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(100),
                            issuer: issuer, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
                            extensions: Certificate.Extensions {
                                Critical(ca ? BasicConstraints.isCertificateAuthority(maxPathLength: nil) : BasicConstraints.notCertificateAuthority)
                                // 실제 인증서처럼 keyUsage·extendedKeyUsage 를 critical 로 둔다.
                                Critical(KeyUsage(digitalSignature: !ca, keyCertSign: ca))
                                if !ca, codeSigning { try Critical(ExtendedKeyUsage([.codeSigning])) }
                            }, issuerPrivateKey: .init(issuerKey))
        }
        return try (certificate(key: rootKey, issuerKey: rootKey, subject: rootName, issuer: rootName, ca: true),
                    certificate(key: intermediateKey, issuerKey: rootKey, subject: intermediateName, issuer: rootName, ca: true),
                    certificate(key: leafKey, issuerKey: intermediateKey, subject: leafName, issuer: intermediateName, ca: false))
    }

    @Test("검증 시각과 기준 기간의 경계를 판정한다", arguments: [
        (-101.0, 0.0, CertificateVerificationResult.Decision.notYetValid),
        (-100.0, 0.0, .valid), (0.0, 99.0, .valid), (0.0, 100.0, .expiringSoon),
        (100.0, 0.0, .expiringSoon), (101.0, 0.0, .expired),
        (0.0, -1.0, .invalidExpiryWarningInterval), (0.0, Double.infinity, .invalidExpiryWarningInterval),
        (0.0, Double.nan, .invalidExpiryWarningInterval),
        (Double.nan, 0.0, .invalidValidationTime), (Double.infinity, 0.0, .invalidValidationTime),
    ])
    func validity(offset: Double, interval: Double, expected: CertificateVerificationResult.Decision) async throws {
        let chain = try chain()
        let signer = try SigningCertificate(certificate: chain.leaf, kind: .publisherSignature) { _ in .active }
        let root = try TrustRoot(name: "루트", pemEncoded: chain.root.serializeAsPEM().pemString)
        let result = await CertificateVerifier().verify(signer, trustRoots: [root], intermediates: [chain.intermediate],
                                                       validationTime: time.addingTimeInterval(offset), expiryWarningInterval: interval)
        #expect(result.decision == expected)
        #expect(result.isAccepted == (expected == .valid || expected == .expiringSoon))
        #expect(result.diagnostic.severity == (expected == .valid ? .ok : expected == .expiringSoon ? .warning : .error))
        #expect(result.diagnostic.detail == nil)
    }

    @Test("폐기·차단은 유효한 체인과 유효하지 않은 체인보다 먼저 거부한다", arguments: [SigningCertificateStatus.revoked, .blocked])
    func rejectedStatus(status: SigningCertificateStatus) async throws {
        let chain = try chain()
        let root = try TrustRoot(name: "루트", pemEncoded: chain.root.serializeAsPEM().pemString)
        let signer = try SigningCertificate(certificate: chain.leaf, kind: .registryAttestation) { _ in status }
        for roots in [[root], []] {
            let result = await CertificateVerifier().verify(signer, trustRoots: roots, intermediates: [chain.intermediate],
                                                           validationTime: time, expiryWarningInterval: 0)
            #expect(result.decision == (status == .revoked ? .revoked : .blocked))
            #expect(!result.isAccepted)
        }
    }

    @Test("다른 루트·중간 누락·빈 루트는 체인 검증을 통과하지 못한다")
    func invalidChains() async throws {
        let chain = try chain()
        let root = try TrustRoot(name: "루트", pemEncoded: chain.root.serializeAsPEM().pemString)
        let other = try TrustRoot(name: "다른 루트", pemEncoded: self.chain().root.serializeAsPEM().pemString)
        let signer = try SigningCertificate(certificate: chain.leaf, kind: .publisherSignature) { _ in .active }
        for (roots, intermediates) in [([other], [chain.intermediate]), ([root], []), ([], [chain.intermediate])] {
            let result = await CertificateVerifier().verify(signer, trustRoots: roots, intermediates: intermediates,
                                                           validationTime: time, expiryWarningInterval: 1000)
            #expect(result.decision == .invalidChain)
        }
    }

    @Test("PEM·DER 메타데이터와 서명 종류를 보존한다", arguments: [SignatureKind.publisherSignature, .registryAttestation])
    func models(kind: SignatureKind) throws {
        let chain = try chain()
        var serializer = DER.Serializer()
        try serializer.serialize(chain.leaf)
        let pem = try SigningCertificate(pemEncoded: chain.leaf.serializeAsPEM().pemString, kind: kind) { _ in .active }
        let der = try SigningCertificate(derEncoded: serializer.serializedBytes, kind: kind) { _ in .active }
        #expect(pem == der)
        #expect(pem.kind == kind)
        #expect(pem.subject == String(describing: chain.leaf.subject))
        #expect(pem.issuer == String(describing: chain.leaf.issuer))
        #expect(pem.notBefore == time.addingTimeInterval(-100))
        #expect(pem.notAfter == time.addingTimeInterval(100))
        #expect(pem.fingerprint == SHA256.hash(data: serializer.serializedBytes).map { String(format: "%02x", $0) }.joined())
        let root = try TrustRoot(name: " 루트 ", pemEncoded: chain.root.serializeAsPEM().pemString)
        #expect(root.name == "루트")
        #expect(root.subject == String(describing: chain.root.subject))
        #expect(root.notBefore == chain.root.notValidBefore)
        #expect(root.notAfter == chain.root.notValidAfter)
        #expect(root.fingerprint == (try CertificateVerifier.fingerprint(chain.root)))
        #expect(try Certificate(pemEncoded: root.pemEncoded) == chain.root)
        // DER(SwiftPM 이 받는 형식)로도 만들 수 있고, 같은 인증서면 같은 값이다.
        var rootSerializer = DER.Serializer()
        try rootSerializer.serialize(chain.root)
        #expect(root.derEncoded == rootSerializer.serializedBytes)
        #expect(try TrustRoot(name: "루트", derEncoded: root.derEncoded) == root)
        #expect(throws: SigningValidationError.emptyTrustRootName) { try TrustRoot(name: " ", derEncoded: root.derEncoded) }
    }

    @Test("지문 대문자·바이트 콜론·앞뒤 공백을 정규화한다")
    func fingerprintNormalization() throws {
        let hex = String(repeating: "ab", count: 32)
        #expect(try CertificateVerifier.normalizeFingerprint(" \n" + hex.uppercased() + " \t") == hex)
        #expect(try CertificateVerifier.normalizeFingerprint(" " + Array(repeating: "AB", count: 32).joined(separator: ":") + " ") == hex)
        for invalid in ["", String(repeating: "a", count: 63), String(repeating: "g", count: 64), ":" + hex, hex + ":", "ab::" + hex, "ab " + hex, String(repeating: "Ａ", count: 64)] {
            #expect(throws: SigningValidationError.invalidFingerprint) { try CertificateVerifier.normalizeFingerprint(invalid) }
        }
    }

    @Test("빈 신뢰 루트 이름과 손상된 인증서를 거부한다")
    func invalidModels() throws {
        #expect(throws: SigningValidationError.emptyTrustRootName) { try TrustRoot(name: " \n\t", pemEncoded: "") }
        #expect(throws: (any Error).self) { try SigningCertificate(pemEncoded: "invalid", kind: .publisherSignature) { _ in .active } }
        #expect(throws: (any Error).self) { try SigningCertificate(derEncoded: [], kind: .publisherSignature) { _ in .active } }
    }

    @Test("코드 서명 용도가 아닌 인증서와 CA 인증서는 체인이 유효해도 서명자로 받지 않는다")
    func rejectsNonCodeSigningSigners() async throws {
        let plain = try chain(leafCodeSigning: false)
        let root = try TrustRoot(name: "루트", pemEncoded: plain.root.serializeAsPEM().pemString)
        for (certificate, intermediates) in [(plain.leaf, [plain.intermediate]), (plain.intermediate, [])] {
            let signer = try SigningCertificate(certificate: certificate, kind: .publisherSignature) { _ in .active }
            let result = await CertificateVerifier().verify(signer, trustRoots: [root], intermediates: intermediates,
                                                           validationTime: time, expiryWarningInterval: 0)
            #expect(result.decision == .notCodeSigningCertificate)
            #expect(!result.isAccepted)
        }
    }

    @Test("basicConstraints 를 읽을 수 없는 인증서는 코드 서명 용도가 있어도 서명자로 받지 않는다")
    func rejectsUnreadableBasicConstraints() async throws {
        let key = P256.Signing.PrivateKey()
        let name = try DistinguishedName { CommonName("손상된 확장") }
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(100),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                // basicConstraints(2.5.29.19)의 값이 DER 이 아니다 — 읽으면 던진다.
                try Certificate.Extensions([Certificate.Extension(oid: [2, 5, 29, 19], critical: true, value: [0xFF][...])])
                try ExtendedKeyUsage([.codeSigning])
            }, issuerPrivateKey: .init(key))
        #expect(throws: (any Error).self) { try certificate.extensions.basicConstraints }
        let signer = try SigningCertificate(certificate: certificate, kind: .publisherSignature) { _ in .active }
        let result = await CertificateVerifier().verify(signer, trustRoots: [], intermediates: [],
                                                       validationTime: time, expiryWarningInterval: 0)
        #expect(result.decision == .notCodeSigningCertificate)
    }

    @Test("keyUsage 에 digitalSignature 가 없으면 코드 서명 용도가 있어도 서명자로 받지 않는다")
    func rejectsKeyUsageWithoutDigitalSignature() async throws {
        let key = P256.Signing.PrivateKey()
        let name = try DistinguishedName { CommonName("암호화 전용") }
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(100),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                KeyUsage(keyEncipherment: true)
                try ExtendedKeyUsage([.codeSigning])
            }, issuerPrivateKey: .init(key))
        let signer = try SigningCertificate(certificate: certificate, kind: .publisherSignature) { _ in .active }
        let result = await CertificateVerifier().verify(signer, trustRoots: [], intermediates: [],
                                                       validationTime: time, expiryWarningInterval: 0)
        #expect(result.decision == .notCodeSigningCertificate)
    }

    @Test("키 지문은 키를 감싼 알고리즘 식별자와 무관하다 — 같은 키 비트열이면 같은 값")
    func keyMaterialIgnoresAlgorithmIdentifier() {
        // SEQUENCE { SEQUENCE { OID }, BIT STRING 00 AA BB } — OID 만 rsaEncryption(…1.1.1) / id-RSASSA-PSS(…1.1.10).
        func spki(lastOIDByte: UInt8) -> [UInt8] {
            [0x30, 0x12, 0x30, 0x0B, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, lastOIDByte, 0x03, 0x03, 0x00, 0xAA, 0xBB]
        }
        let plain = CertificateVerifier.keyMaterial(subjectPublicKeyInfo: spki(lastOIDByte: 0x01)[...])
        #expect(plain == [0xAA, 0xBB])
        #expect(CertificateVerifier.keyMaterial(subjectPublicKeyInfo: spki(lastOIDByte: 0x0A)[...]) == plain)
        // 구조를 읽지 못하면 입력 전체를 쓴다(같은 입력은 같은 값).
        #expect(CertificateVerifier.keyMaterial(subjectPublicKeyInfo: [0xFF][...]) == [0xFF])
    }

    @Test("저장 상태는 공개키 지문으로 조회한다 — 같은 키의 다른 인증서도 같은 키로 찾는다")
    func statusIsLookedUpByPublicKey() throws {
        let chain = try chain()
        var asked: [String] = []
        let signer = try SigningCertificate(certificate: chain.leaf, kind: .publisherSignature) { key in
            asked.append(key)
            return .revoked
        }
        #expect(asked == [CertificateVerifier.publicKeyFingerprint(chain.leaf)])
        #expect(signer.publicKeyFingerprint == asked[0])
        #expect(signer.publicKeyFingerprint != signer.fingerprint)
        #expect(Checksum.isSHA256Hex(signer.publicKeyFingerprint))
        #expect(signer.status == .revoked)
        // 조회가 실패하면 상태를 모르는 채로 만들어지지 않는다.
        struct LookupFailed: Error {}
        #expect(throws: LookupFailed.self) {
            try SigningCertificate(certificate: chain.leaf, kind: .publisherSignature) { _ in throw LookupFailed() }
        }
    }

    @Test("CA 가 아닌 인증서는 신뢰 루트로 등록할 수 없다")
    func trustRootMustBeCA() throws {
        let chain = try chain()
        #expect(throws: SigningValidationError.trustRootIsNotCertificateAuthority) {
            try TrustRoot(name: "리프", pemEncoded: chain.leaf.serializeAsPEM().pemString)
        }
    }
}
