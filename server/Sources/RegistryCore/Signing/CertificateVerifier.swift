import Crypto
import Foundation
import SwiftASN1
import X509

/// 기계 판정과 기존 사람이 읽는 진단을 함께 제공한다.
public struct CertificateVerificationResult: Equatable, Sendable {
    public enum Decision: String, Equatable, Sendable {
        case valid, expiringSoon, expired, notYetValid, revoked, blocked, invalidChain, invalidExpiryWarningInterval, invalidValidationTime
    }

    public let decision: Decision
    public let diagnostic: DiagnosticItem
    public var isAccepted: Bool { decision == .valid || decision == .expiringSoon }

    init(_ decision: Decision, title: String) {
        self.decision = decision
        self.diagnostic = DiagnosticItem(severity: decision == .valid ? .ok : decision == .expiringSoon ? .warning : .error,
                                         title: title)
    }
}

/// 외부 I/O 없이 주어진 신뢰 앵커·시각·저장 상태만 검증한다.
public struct CertificateVerifier: Sendable {
    public init() {}

    public static func fingerprint(_ certificate: Certificate) throws -> String {
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return SHA256.hash(data: serializer.serializedBytes).map { String(format: "%02x", $0) }.joined()
    }

    public static func normalizeFingerprint(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || (parts.count == 32 && parts.allSatisfy { $0.count == 2 }) else {
            throw SigningValidationError.invalidFingerprint
        }
        let normalized = parts.joined().lowercased()
        guard Checksum.isSHA256Hex(normalized) else { throw SigningValidationError.invalidFingerprint }
        return normalized
    }

    /// 유효기간의 양 끝은 RFC5280과 동일하게 포함한다. 저장 상태를 최우선으로 거부한다.
    public func verify(_ signer: SigningCertificate, trustRoots: [TrustRoot], intermediates: [Certificate],
                       validationTime: Date, expiryWarningInterval: TimeInterval) async -> CertificateVerificationResult {
        switch signer.status {
        case .revoked: return .init(.revoked, title: "서명 인증서가 폐기되었습니다")
        case .blocked: return .init(.blocked, title: "서명 인증서가 차단되었습니다")
        case .active: break
        }
        guard validationTime.timeIntervalSince1970.isFinite else {
            return .init(.invalidValidationTime, title: "검증 시각이 올바르지 않습니다")
        }
        guard expiryWarningInterval.isFinite, expiryWarningInterval >= 0 else {
            return .init(.invalidExpiryWarningInterval, title: "만료 임박 기준 기간이 올바르지 않습니다")
        }
        if validationTime < signer.notBefore { return .init(.notYetValid, title: "서명 인증서가 아직 유효하지 않습니다") }
        if validationTime > signer.notAfter { return .init(.expired, title: "서명 인증서가 만료되었습니다") }
        var verifier = X509.Verifier(rootCertificates: CertificateStore(trustRoots.map(\.certificate))) {
            RFC5280Policy(validationTime: validationTime)
        }
        guard case .validCertificate = await verifier.validate(leaf: signer.certificate, intermediates: CertificateStore(intermediates)) else {
            // 원본 정책 실패 문구는 외부 인증서의 내용을 포함할 수 있어 전달하지 않는다.
            return .init(.invalidChain, title: "신뢰할 수 있는 인증서 체인을 확인하지 못했습니다")
        }
        if signer.notAfter.timeIntervalSince(validationTime) <= expiryWarningInterval {
            return .init(.expiringSoon, title: "서명 인증서의 만료가 임박했습니다")
        }
        return .init(.valid, title: "서명 인증서가 유효합니다")
    }
}
