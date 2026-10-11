import Crypto
import Foundation
import RegistryCore
import X509

/// 테스트 안에서 생성한 CA 와 동일 키의 서로 다른 코드 서명 인증서.
enum SigningTestCertificates {
    static let time = Date(timeIntervalSince1970: 1_700_000_000)
    /// - Returns: `bundled` 는 «중간 CA 경유» 서명자의 단독 PEM 과 «서명자 + 중간» 묶음이다.
    static func chain(codeSigning: Bool = true) throws
        -> (root: TrustRoot, first: String, second: String, bundled: (leafOnly: String, withIntermediate: String)) {
        let rootKey = P256.Signing.PrivateKey()
        let leafKey = P256.Signing.PrivateKey()
        let rootName = try DistinguishedName { CommonName("테스트 루트") }
        func certificate(key: P256.Signing.PrivateKey, ca: Bool) throws -> Certificate {
            try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(90 * 24 * 60 * 60),
                            issuer: rootName, subject: ca ? rootName : DistinguishedName { CommonName("테스트 서명자") },
                            signatureAlgorithm: .ecdsaWithSHA256,
                            extensions: Certificate.Extensions {
                                Critical(ca ? BasicConstraints.isCertificateAuthority(maxPathLength: nil) : BasicConstraints.notCertificateAuthority)
                                Critical(KeyUsage(digitalSignature: !ca, keyCertSign: ca))
                                if !ca, codeSigning { try Critical(ExtendedKeyUsage([.codeSigning])) }
                            }, issuerPrivateKey: .init(rootKey))
        }
        // 중간 CA 를 거친 체인(실제 발급 형태): 루트 → 중간 → 서명자. 묶음은 «서명자, 중간» 순서의 PEM 이다.
        let intermediateKey = P256.Signing.PrivateKey()
        let intermediateName = try DistinguishedName { CommonName("테스트 중간") }
        func issued(key: P256.Signing.PrivateKey, subject: DistinguishedName, issuer: DistinguishedName,
                    issuerKey: P256.Signing.PrivateKey, ca: Bool) throws -> Certificate {
            try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(90 * 24 * 60 * 60),
                            issuer: issuer, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
                            extensions: Certificate.Extensions {
                                Critical(ca ? BasicConstraints.isCertificateAuthority(maxPathLength: nil) : BasicConstraints.notCertificateAuthority)
                                Critical(KeyUsage(digitalSignature: !ca, keyCertSign: ca))
                                if !ca { try Critical(ExtendedKeyUsage([.codeSigning])) }
                            }, issuerPrivateKey: .init(issuerKey))
        }
        let intermediate = try issued(key: intermediateKey, subject: intermediateName, issuer: rootName, issuerKey: rootKey, ca: true)
        let viaIntermediate = try issued(key: P256.Signing.PrivateKey(), subject: DistinguishedName { CommonName("중간 경유 서명자") },
                                         issuer: intermediateName, issuerKey: intermediateKey, ca: false)
        let leafPEM = try viaIntermediate.serializeAsPEM().pemString
        let bundled = try (leafOnly: leafPEM, withIntermediate: leafPEM + "\n" + intermediate.serializeAsPEM().pemString)
        return try (TrustRoot(name: "루트", certificate: certificate(key: rootKey, ca: true)),
                    certificate(key: leafKey, ca: false).serializeAsPEM().pemString,
                    certificate(key: leafKey, ca: false).serializeAsPEM().pemString, bundled)
    }
}
