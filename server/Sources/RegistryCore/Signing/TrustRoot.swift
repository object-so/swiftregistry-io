import Foundation
import SwiftASN1
import X509

public enum SigningValidationError: Error, Equatable, Sendable {
    case invalidFingerprint
    case emptyTrustRootName
    /// PEM 묶음에 인증서가 없거나 너무 많다.
    case invalidCertificateBundle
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

    /// SwiftPM 이 신뢰 루트로 받는 형식(DER). 다시 직렬화한 정규 DER 이다.
    public let derEncoded: [UInt8]

    public init(name: String, certificate: Certificate) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SigningValidationError.emptyTrustRootName }
        // 신뢰 앵커는 다른 인증서를 발급할 수 있는 CA 여야 한다. 리프 인증서를 앵커로 등록하면 그 인증서 자체가
        // 체인 검증 없이 통과한다.
        guard case .isCertificateAuthority = try certificate.extensions.basicConstraints else {
            throw SigningValidationError.trustRootIsNotCertificateAuthority
        }
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        self.name = name
        self.certificate = certificate
        self.derEncoded = serializer.serializedBytes
        self.fingerprint = CertificateVerifier.fingerprint(derEncoded: derEncoded)
        self.pemEncoded = try certificate.serializeAsPEM().pemString
    }

    public init(name: String, pemEncoded: String) throws {
        // 이름을 먼저 본다 — 빈 이름이면 인증서를 해석하지 않고 거부한다.
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SigningValidationError.emptyTrustRootName }
        try self.init(name: name, certificate: Certificate(pemEncoded: pemEncoded))
    }

    public init(name: String, derEncoded: [UInt8]) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SigningValidationError.emptyTrustRootName }
        try self.init(name: name, certificate: Certificate(derEncoded: derEncoded))
    }
}
