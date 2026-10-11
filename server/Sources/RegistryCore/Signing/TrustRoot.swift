import Foundation
import X509

public enum SigningValidationError: Error, Equatable, Sendable {
    case invalidFingerprint
    case emptyTrustRootName
}

/// 신뢰 앵커의 이름과 인증서 메타데이터를 보관한다.
public struct TrustRoot: Equatable, Sendable {
    public let name: String
    public let certificate: Certificate
    public let fingerprint: String
    public let pemEncoded: String
    public var subject: String { String(describing: certificate.subject) }
    public var notBefore: Date { certificate.notValidBefore }
    public var notAfter: Date { certificate.notValidAfter }

    public init(name: String, pemEncoded: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SigningValidationError.emptyTrustRootName }
        let certificate = try Certificate(pemEncoded: pemEncoded)
        self.name = name
        self.certificate = certificate
        self.fingerprint = try CertificateVerifier.fingerprint(certificate)
        self.pemEncoded = try certificate.serializeAsPEM().pemString
    }
}
