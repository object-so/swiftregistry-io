import Crypto
import Foundation
import SwiftASN1
import X509

/// 기계 판정과 기존 사람이 읽는 진단을 함께 제공한다.
public struct CertificateVerificationResult: Equatable, Sendable {
    public enum Decision: String, Equatable, Sendable {
        case valid, expiringSoon, expired, notYetValid, revoked, blocked, invalidChain, notCodeSigningCertificate
        case invalidExpiryWarningInterval, invalidValidationTime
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

/// `RFC5280Policy` 는 extendedKeyUsage 를 «처리하는 확장»으로 선언하지 않는다. 그래서 이 확장이 critical 인 인증서(실제
/// 코드 서명 인증서의 일반적인 형태)는 «처리되지 않은 critical 확장»으로 체인 검증에서 거부된다. keyUsage 는 선언만 하고
/// 값을 보지 않는다(라이브러리의 주석). 이 정책이 두 확장을 처리한다고 선언하고, 선언한 만큼 체인 전체에서 실제로 확인한다.
struct CodeSigningChainPolicy: VerifierPolicy {
    let verifyingCriticalExtensions: [ASN1ObjectIdentifier] = [.X509ExtensionID.keyUsage, .X509ExtensionID.extendedKeyUsage]

    mutating func chainMeetsPolicyRequirements(chain: UnverifiedCertificateChain) async -> PolicyEvaluationResult {
        for (index, certificate) in chain.enumerated() {
            do {
                // 용도를 제한한 인증서(리프·발급자 모두)는 코드 서명을 허용해야 한다.
                if let usages = try certificate.extensions.extendedKeyUsage, !usages.contains(.codeSigning), !usages.contains(.any) {
                    return .failsToMeetPolicy(PolicyFailureReason("extendedKeyUsage"))
                }
                // 발급자는 인증서에 서명할 수 있어야 하고, 리프는 서명할 수 있어야 한다.
                if let keyUsage = try certificate.extensions.keyUsage, !(index == 0 ? keyUsage.digitalSignature : keyUsage.keyCertSign) {
                    return .failsToMeetPolicy(PolicyFailureReason("keyUsage"))
                }
            } catch {
                return .failsToMeetPolicy(PolicyFailureReason("extensions"))
            }
        }
        return .meetsPolicy
    }
}

/// 외부 I/O 없이 주어진 신뢰 앵커·시각·저장 상태만 검증한다.
public struct CertificateVerifier: Sendable {
    public init() {}

    public static func fingerprint(_ certificate: Certificate) throws -> String {
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return fingerprint(derEncoded: serializer.serializedBytes)
    }

    static func fingerprint(derEncoded: [UInt8]) -> String {
        SHA256.hash(data: derEncoded).map { String(format: "%02x", $0) }.joined()
    }

    /// 공개키 자체의 SHA-256. 인증서의 서명 부분과 무관하고(``SigningCertificate`` 의 설명 참고), **키를 감싼 표기와도
    /// 무관해야 한다** — SubjectPublicKeyInfo 전체를 해시하면 알고리즘 식별자(예: 같은 RSA 키의 `rsaEncryption` 과
    /// `id-RSASSA-PSS`)만 바꿔 다시 발급받은 인증서가 다른 키로 보여 키 단위의 폐기·차단을 피한다.
    public static func publicKeyFingerprint(_ certificate: Certificate) -> String {
        let key = certificate.publicKey
        // 타원곡선 키는 같은 점을 정규(비압축) 표현으로 맞춘다. 그 밖의 키는 SPKI 의 키 비트열만 쓴다.
        let material: [UInt8] = if let ec = P256.Signing.PublicKey(key) {
            Array(ec.x963Representation)
        } else if let ec = P384.Signing.PublicKey(key) {
            Array(ec.x963Representation)
        } else if let ec = P521.Signing.PublicKey(key) {
            Array(ec.x963Representation)
        } else {
            keyMaterial(subjectPublicKeyInfo: key.subjectPublicKeyInfoBytes)
        }
        return fingerprint(derEncoded: material)
    }

    /// SubjectPublicKeyInfo 에서 알고리즘 식별자를 뺀 키 비트열(RSA 는 `(n, e)`). 구조를 읽지 못하면 전체를 그대로 쓴다
    /// (그래도 같은 입력은 같은 값이다).
    static func keyMaterial(subjectPublicKeyInfo: ArraySlice<UInt8>) -> [UInt8] {
        let bits = try? DER.sequence(DER.parse(subjectPublicKeyInfo), identifier: .sequence) { nodes -> [UInt8] in
            _ = nodes.next()   // AlgorithmIdentifier
            return try Array(ASN1BitString(derEncoded: &nodes).bytes)
        }
        return bits ?? Array(subjectPublicKeyInfo)
    }

    /// PEM 묶음을 인증서 목록으로 읽는다. 관례대로 **첫 인증서가 서명자**이고 나머지는 중간 인증서다 — 실제 코드 서명
    /// 인증서는 대개 중간 CA 를 거쳐 발급되므로, 중간 인증서를 함께 받지 못하면 신뢰 루트까지 닿지 못한다.
    /// - Throws: 인증서가 하나도 없거나 `maxCount` 를 넘거나(검증 비용의 상한) 해석할 수 없으면 던진다.
    public static func certificates(pemBundle: String, maxCount: Int = 8) throws -> [Certificate] {
        let documents = try PEMDocument.parseMultiple(pemString: pemBundle)
        guard !documents.isEmpty, documents.count <= maxCount else { throw SigningValidationError.invalidCertificateBundle }
        return try documents.map { try Certificate(pemDocument: $0) }
    }

    public static func certificates(encoded: Data) throws -> [SigningCertificate.Intermediate] {
        if let pem = String(data: encoded, encoding: .utf8), pem.contains("-----BEGIN") {
            return try certificates(pemBundle: pem)
        }
        return [try Certificate(derEncoded: Array(encoded))]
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
        // 서명자는 코드 서명 용도의 최종 인증서여야 한다. 신뢰 루트에 닿는다는 것만으로는 부족하다 — 같은 CA 가 발급한
        // TLS 서버 인증서나 하위 CA 인증서가 패키지 서명자로 통과하면 안 된다. 확장을 읽지 못해도 거부한다.
        // `try?` 로 읽으면 손상된 basicConstraints 가 «없음»과 같아져 CA 검사를 통과한다 — 두 확장 모두 읽기 실패는 거부다.
        let suitable: Bool
        do {
            let extensions = signer.certificate.extensions
            let isCA: Bool = if case .isCertificateAuthority = try extensions.basicConstraints { true } else { false }
            // keyUsage 가 있으면 발급자가 용도를 제한한 것이다 — 서명(digitalSignature)이 빠져 있으면 받지 않는다.
            let maySign = try extensions.keyUsage?.digitalSignature ?? true
            suitable = try !isCA && maySign && extensions.extendedKeyUsage?.contains(.codeSigning) == true
        } catch {
            suitable = false
        }
        guard suitable else { return .init(.notCodeSigningCertificate, title: "코드 서명 용도의 인증서가 아닙니다") }
        if validationTime < signer.notBefore { return .init(.notYetValid, title: "서명 인증서가 아직 유효하지 않습니다") }
        if validationTime > signer.notAfter { return .init(.expired, title: "서명 인증서가 만료되었습니다") }
        var verifier = X509.Verifier(rootCertificates: CertificateStore(trustRoots.map(\.certificate))) {
            RFC5280Policy(validationTime: validationTime)
            CodeSigningChainPolicy()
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
