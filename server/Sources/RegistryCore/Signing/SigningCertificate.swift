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
///
/// 🔴 **저장 상태(폐기·차단)는 호출자가 값으로 넘기지 않는다.** 생성할 때 ``publicKeyFingerprint`` 로 조회하게 한다.
///  - 인증서 지문(``fingerprint``)은 DER 전체의 해시라, 서명 부분만 다르게 인코딩한 같은 인증서(예: ECDSA 의 `s` 를
///    뒤집은 서명)는 지문이 달라진다. 지문으로 폐기를 찾으면 그렇게 다시 인코딩한 인증서가 «처음 보는 인증서»로 통과한다.
///  - 공개키 지문은 서명 부분과 무관하고, 같은 키로 다시 발급받은 인증서도 같은 값이다. 그래서 폐기·차단은 **키 단위**로
///    적용된다(거부하는 쪽으로 넓다).
///  - 상태를 인자로 받으면 조회를 잊은 호출자가 `.active` 를 넘겨도 타입이 막지 못한다.
public struct SigningCertificate: Equatable, Sendable {
    /// 중간 인증서의 타입. API 계층이 X509 를 직접 import 하지 않고 이 이름으로 가리킨다.
    public typealias Intermediate = Certificate

    public let certificate: Certificate
    /// 인증서 DER 의 SHA-256(소문자 hex). 표시·식별용이다 — 폐기·차단의 조회 키로 쓰지 않는다.
    public let fingerprint: String
    /// 공개키 비트열의 SHA-256(소문자 hex, ``CertificateVerifier/publicKeyFingerprint(_:)`` — SubjectPublicKeyInfo 전체의 해시가 아니다). 폐기·차단 상태의 조회 키.
    public let publicKeyFingerprint: String
    public var subject: String { String(describing: certificate.subject) }
    public var issuer: String { String(describing: certificate.issuer) }
    public var notBefore: Date { certificate.notValidBefore }
    public var notAfter: Date { certificate.notValidAfter }
    public let status: SigningCertificateStatus
    public let kind: SignatureKind

    /// - Parameter statusOf: 공개키 지문으로 저장 상태를 찾는다. 조회에 실패하면 던진다(상태를 모르는 채로 만들지 않는다).
    public init(certificate: Certificate, kind: SignatureKind,
                statusOf: (_ publicKeyFingerprint: String) throws -> SigningCertificateStatus) throws {
        self.certificate = certificate
        self.fingerprint = try CertificateVerifier.fingerprint(certificate)
        self.publicKeyFingerprint = CertificateVerifier.publicKeyFingerprint(certificate)
        self.status = try statusOf(publicKeyFingerprint)
        self.kind = kind
    }

    public init(pemEncoded: String, kind: SignatureKind,
                statusOf: (_ publicKeyFingerprint: String) throws -> SigningCertificateStatus) throws {
        try self.init(certificate: Certificate(pemEncoded: pemEncoded), kind: kind, statusOf: statusOf)
    }

    public init(derEncoded: [UInt8], kind: SignatureKind,
                statusOf: (_ publicKeyFingerprint: String) throws -> SigningCertificateStatus) throws {
        try self.init(certificate: Certificate(derEncoded: derEncoded), kind: kind, statusOf: statusOf)
    }
}
