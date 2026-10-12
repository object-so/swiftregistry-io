import Crypto
import Foundation
import RegistryCore
@_spi(CMS) import X509

/// 고정 시각의 P-256 코드 서명 체인과 CMS 서명을 테스트 안에서 생성한다.
public struct PackageSignatureTestCertificates: Sendable {
    public static let time = Date(timeIntervalSince1970: 1_700_000_000)
    public let root: TrustRoot
    public let signer: SigningCertificate
    private let intermediates: [Certificate]
    private let key: P256.Signing.PrivateKey
    /// 서명자 인증서를 발급한 쪽(같은 키로 다시 발급한 인증서를 만들 때 쓴다).
    private let issuerKey: P256.Signing.PrivateKey
    private let issuerName: DistinguishedName

    public init(intermediate: Bool = false, codeSigning: Bool = true, lifetime: TimeInterval = 100) throws {
        let time = Self.time
        let rootKey = P256.Signing.PrivateKey()
        let intermediateKey = P256.Signing.PrivateKey()
        let leafKey = P256.Signing.PrivateKey()
        let rootName = try DistinguishedName { CommonName("테스트 루트") }
        let intermediateName = try DistinguishedName { CommonName("테스트 중간 CA") }
        func certificate(key: P256.Signing.PrivateKey, issuerKey: P256.Signing.PrivateKey,
                         subject: DistinguishedName, issuer: DistinguishedName, ca: Bool) throws -> Certificate {
            try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(lifetime),
                            issuer: issuer, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
                            extensions: Certificate.Extensions {
                                Critical(ca ? BasicConstraints.isCertificateAuthority(maxPathLength: nil) : BasicConstraints.notCertificateAuthority)
                                Critical(KeyUsage(digitalSignature: !ca, keyCertSign: ca))
                                if !ca, codeSigning { try Critical(ExtendedKeyUsage([.codeSigning])) }
                            }, issuerPrivateKey: .init(issuerKey))
        }
        root = try TrustRoot(name: "루트", certificate: certificate(key: rootKey, issuerKey: rootKey, subject: rootName, issuer: rootName, ca: true))
        intermediates = intermediate ? [try certificate(key: intermediateKey, issuerKey: rootKey, subject: intermediateName, issuer: rootName, ca: true)] : []
        let leaf = try certificate(key: leafKey, issuerKey: intermediate ? intermediateKey : rootKey,
                                   subject: DistinguishedName { CommonName("테스트 서명자") }, issuer: intermediate ? intermediateName : rootName, ca: false)
        signer = try SigningCertificate(certificate: leaf, kind: .publisherSignature) { _ in .active }
        key = leafKey
        issuerKey = intermediate ? intermediateKey : rootKey
        issuerName = intermediate ? intermediateName : rootName
    }

    /// 패키지 서명에 쓸 수 없는 키(P-384)의 코드 서명 인증서(PEM, 자체 서명).
    public static func unsupportedKeyPEM() throws -> String {
        let key = P384.Signing.PrivateKey()
        let name = try DistinguishedName { CommonName("P-384 서명자") }
        return try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
                               notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(100),
                               issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA384,
                               extensions: Certificate.Extensions {
                                   Critical(BasicConstraints.notCertificateAuthority)
                                   Critical(KeyUsage(digitalSignature: true))
                                   try Critical(ExtendedKeyUsage([.codeSigning]))
                               }, issuerPrivateKey: .init(key)).serializeAsPEM().pemString
    }

    public var pemBundle: String {
        get throws {
            try ([signer.certificate] + intermediates).map { try $0.serializeAsPEM().pemString }.joined(separator: "\n")
        }
    }

    public func sign(_ bytes: [UInt8], detached: Bool = true) throws -> [UInt8] {
        try CMS.sign(Data(bytes), signatureAlgorithm: .ecdsaWithSHA256, additionalIntermediateCertificates: intermediates,
                     certificate: signer.certificate, privateKey: .init(key), signingTime: Self.time, detached: detached)
    }

    /// **같은 키**로 다시 발급받은 다른 인증서(일련번호가 달라 지문이 다르다)로 서명한다.
    public func signWithReissuedCertificate(_ bytes: [UInt8]) throws -> [UInt8] {
        let time = Self.time
        let reissued = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: time.addingTimeInterval(-100), notValidAfter: time.addingTimeInterval(100),
            issuer: issuerName, subject: DistinguishedName { CommonName("테스트 서명자") }, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try Critical(ExtendedKeyUsage([.codeSigning]))
            }, issuerPrivateKey: .init(issuerKey))
        return try CMS.sign(Data(bytes), signatureAlgorithm: .ecdsaWithSHA256, additionalIntermediateCertificates: intermediates,
                            certificate: reissued, privateKey: .init(key), signingTime: time, detached: true)
    }
}
