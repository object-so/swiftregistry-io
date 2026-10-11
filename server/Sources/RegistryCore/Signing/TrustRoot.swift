import Foundation
import X509

public enum SigningValidationError: Error, Equatable, Sendable {
    case invalidFingerprint
    case emptyTrustRootName
    /// 신뢰 루트로 등록하려는 인증서가 CA 가 아니다(basicConstraints).
    case trustRootIsNotCertificateAuthority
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
        // 신뢰 앵커는 다른 인증서를 발급할 수 있는 CA 여야 한다. 리프 인증서를 앵커로 등록하면 그 인증서 자체가
        // 체인 검증 없이 통과한다.
        guard case .isCertificateAuthority = try certificate.extensions.basicConstraints else {
            throw SigningValidationError.trustRootIsNotCertificateAuthority
        }
        self.name = name
        self.certificate = certificate
        self.fingerprint = try CertificateVerifier.fingerprint(certificate)
        self.pemEncoded = try certificate.serializeAsPEM().pemString
    }
}
