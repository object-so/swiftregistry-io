import Crypto
import Foundation
import SwiftASN1
@_spi(CMS) import X509

/// CMS 판정과 인증서 판정을 기존 진단 형식으로 전달한다. 외부 CMS 오류 원문은 노출하지 않는다.
public struct PackageSignatureVerificationResult: Sendable {
    public enum Decision: String, Sendable {
        case accepted, unsupportedFormat, invalidSignature, invalidChain, rejectedCertificate
    }
    public let decision: Decision
    public let signer: SigningCertificate?
    public let diagnostic: DiagnosticItem
    public let certificateDecision: CertificateVerificationResult.Decision?
    public var isAccepted: Bool { decision == .accepted }
}

/// SE-0391의 단일 ECDSA P-256 분리 서명 검증. 저장 상태 조회 실패는 호출자에게 전파한다.
public struct PackageSignatureVerifier: Sendable {
    public init() {}

    /// 패키지 서명에 쓸 수 있는 키(ECDSA P-256)인지. 인증서 자체가 유효해도 이 조건을 못 맞추면 publish 가 거부되므로,
    /// 로컬 진단(`signing doctor`)도 같은 함수를 쓴다.
    public static func supportsSigningKey(_ certificate: Certificate) -> Bool { P256.Signing.PublicKey(certificate.publicKey) != nil }
    public static let unsupportedKeyTitle = "ECDSA P-256 서명이 필요합니다"

    public func verify(format: String, signatureBytes: [UInt8], dataBytes: [UInt8], trustRoots: [TrustRoot],
                       statusOf: (String) throws -> SigningCertificateStatus,
                       validationTime: Date, expiryWarningInterval: TimeInterval) async throws -> PackageSignatureVerificationResult {
        func rejected(_ decision: PackageSignatureVerificationResult.Decision, _ title: String) -> PackageSignatureVerificationResult {
            .init(decision: decision, signer: nil, diagnostic: DiagnosticItem(severity: .error, title: title), certificateDecision: nil)
        }
        guard format == "cms-1.0.0" else { return rejected(.unsupportedFormat, "지원하지 않는 패키지 서명 형식입니다") }
        guard validationTime.timeIntervalSince1970.isFinite, expiryWarningInterval.isFinite, expiryWarningInterval >= 0 else {
            return rejected(.rejectedCertificate, "서명 검증 시각 또는 만료 임박 기준이 올바르지 않습니다")
        }
        let certificates: [Certificate]
        var claimedSigner: Certificate?
        do {
            // CMS의 내부 타입은 공개되지 않는다. 인증서 묶음과 알고리즘만 ASN.1에서 읽고,
            // 구조·서명자 개수·분리 서명·데이터 무결성의 권위 있는 검증은 CMS API에 맡긴다.
            func children(_ node: ASN1Node) throws -> [ASN1Node] {
                guard case .constructed(let nodes) = node.content else { throw SigningValidationError.invalidCertificateBundle }
                return Array(nodes)
            }
            let content = try children(BER.parse(signatureBytes))
            guard content.count == 2 else { return rejected(.invalidSignature, "CMS 서명이 올바르지 않습니다") }
            let wrapper = try children(content[1])
            guard wrapper.count == 1 else { return rejected(.invalidSignature, "CMS 서명이 올바르지 않습니다") }
            let signedData = try children(wrapper[0])
            guard signedData.count >= 5, let signerSet = signedData.last else { return rejected(.invalidSignature, "CMS 서명이 올바르지 않습니다") }
            let signers = try children(signerSet)
            guard signers.count == 1 else { return rejected(.invalidSignature, "CMS 서명자는 한 명이어야 합니다") }
            let fields = try children(signers[0])
            // `cms-1.0.0` 은 SHA-256 이다. 서명 알고리즘(ECDSA-SHA256)만 보면, 내용 다이제스트를 다른 알고리즘으로 선언한
            // CMS 가 형식에 맞는 것으로 통과한다 — SignedData.digestAlgorithms 의 모든 항목과 SignerInfo.digestAlgorithm 이
            // SHA-256 이어야 한다.
            let sha256: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 1]
            func isSHA256(_ algorithmIdentifier: ASN1Node) throws -> Bool {
                guard let oid = try children(algorithmIdentifier).first else { return false }
                return try ASN1ObjectIdentifier(derEncoded: oid) == sha256
            }
            let declaredDigests = try children(signedData[1])
            guard !declaredDigests.isEmpty, try declaredDigests.allSatisfy(isSHA256), fields.count > 2, try isSHA256(fields[2]) else {
                return rejected(.invalidSignature, "SHA-256 다이제스트가 필요합니다")
            }
            let algorithmIndex = fields.count > 3 && fields[3].identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) ? 4 : 3
            guard fields.count > algorithmIndex,
                  let algorithm = try children(fields[algorithmIndex]).first,
                  try ASN1ObjectIdentifier(derEncoded: algorithm) == [1, 2, 840, 10045, 4, 3, 2],
                  let certificateSet = signedData.dropFirst(3).first(where: { $0.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) }) else {
                return rejected(.invalidSignature, "ECDSA P-256 서명이 필요합니다")
            }
            certificates = try children(certificateSet).map { try Certificate(derEncoded: $0) }
            if fields[1].identifier == .sequence {
                let identity = try children(fields[1])
                if identity.count == 2 {
                    let issuer = try DistinguishedName(derEncoded: identity[0])
                    let serial = try Certificate.SerialNumber(bytes: ArraySlice<UInt8>(derEncoded: identity[1]))
                    claimedSigner = certificates.first { $0.issuer == issuer && $0.serialNumber == serial }
                }
            }
        } catch { return rejected(.invalidSignature, "CMS 서명이 올바르지 않습니다") }
        let cms = await CMS.isValidSignature(dataBytes: Data(dataBytes), signatureBytes: Data(signatureBytes),
                                            trustRoots: CertificateStore(trustRoots.map(\.certificate)), allowAttachedContent: false) {
            RFC5280Policy(validationTime: validationTime)
            CodeSigningChainPolicy()
        }
        let certificate: Certificate
        let chainValid: Bool
        switch cms {
        case .success(let valid): certificate = valid.signer; chainValid = true
        case .failure(.unableToValidateSigner(let failure)): certificate = failure.signer; chainValid = false
        case .failure(.invalidCMSBlock):
            // 실패 시 지문은 CMS가 주장하는 서명자의 식별 정보이며, 유효한 서명이라는 판정이 아니다.
            let signer = try claimedSigner.map { try SigningCertificate(certificate: $0, kind: .publisherSignature, statusOf: statusOf) }
            return .init(decision: .invalidSignature, signer: signer,
                         diagnostic: DiagnosticItem(severity: .error, title: "패키지 서명을 검증할 수 없습니다"), certificateDecision: nil)
        }
        guard Self.supportsSigningKey(certificate) else { return rejected(.invalidSignature, Self.unsupportedKeyTitle) }
        let signer = try SigningCertificate(certificate: certificate, kind: .publisherSignature, statusOf: statusOf)
        let result = await CertificateVerifier().verify(signer, trustRoots: trustRoots, intermediates: certificates,
                                                        validationTime: validationTime, expiryWarningInterval: expiryWarningInterval)
        let decision: PackageSignatureVerificationResult.Decision = result.isAccepted && chainValid ? .accepted : result.decision == .invalidChain ? .invalidChain : .rejectedCertificate
        return .init(decision: decision, signer: signer, diagnostic: result.diagnostic, certificateDecision: result.decision)
    }
}
