import Foundation
import SwiftASN1
import X509

/// 발행자 서명과 레지스트리 증명을 구분한다.
public enum SignatureKind: String, Equatable, Sendable {
    case publisherSignature
    case registryAttestation
}

/// 레지스트리가 보관하는 인증서 상태. CRL·OCSP 상태와는 별개다.
public enum SigningCertificateStatus: String, Equatable, Sendable {
    case active
    case revoked
    case blocked
}

/// 원본 인증서에서만 메타데이터를 유도하여 지문과 검증 대상의 불일치를 막는다.
public struct SigningCertificate: Equatable, Sendable {
    public let certificate: Certificate
    public let fingerprint: String
    public var subject: String { String(describing: certificate.subject) }
    public var issuer: String { String(describing: certificate.issuer) }
    public var notBefore: Date { certificate.notValidBefore }
    public var notAfter: Date { certificate.notValidAfter }
    public let status: SigningCertificateStatus
    public let kind: SignatureKind

    public init(certificate: Certificate, status: SigningCertificateStatus, kind: SignatureKind) throws {
        self.certificate = certificate
        self.fingerprint = try CertificateVerifier.fingerprint(certificate)
        self.status = status
        self.kind = kind
    }

    public init(pemEncoded: String, status: SigningCertificateStatus, kind: SignatureKind) throws {
        try self.init(certificate: Certificate(pemEncoded: pemEncoded), status: status, kind: kind)
    }

    public init(derEncoded: [UInt8], status: SigningCertificateStatus, kind: SignatureKind) throws {
        try self.init(certificate: Certificate(derEncoded: derEncoded), status: status, kind: kind)
    }
}
