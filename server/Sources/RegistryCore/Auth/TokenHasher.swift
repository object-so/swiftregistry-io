import Crypto
import Foundation

public enum AccountChallengePurpose: String, Codable, CaseIterable, Sendable {
    case proof = "account_proof"
    case passkey = "account_passkey"
    case passkeyRegistration = "account_passkey_registration"
    case socialReauthentication = "account_social_reauthentication"
    case socialLink = "account_social_link"
    case ssoReauthentication = "account_sso_reauthentication"
    case ssoResult = "account_sso_result"
}

/// API 토큰의 **생성·해시**(평문은 절대 저장하지 않는다). 토큰 해시는 `SHA-256(plaintext + pepper)`의 소문자
/// hex로, pepper(`TOKEN_HASH_PEPPER`)는 **주입**받는다 — DB가 유출돼도 pepper 없이는 해시를 사전계산할 수 없다.
/// 빈 pepper는 거부한다(fail-closed). RegistryCore에 두어(Vapor 비의존, swift-crypto만 사용) API·CLI가 공유한다.
///
/// **계약**: ``generate()``가 반환하는 평문은 호출부가 **발급 응답에 1회만** 노출하고 어디에도 저장하지 않는다.
/// 저장은 해시(`token_hash`)만 한다. 검증은 제시된 평문을 ``hash(_:)``해 저장 해시와 ``constantTimeEquals(_:_:)``로
/// 비교한다(타이밍 누출 방지).
public struct TokenHasher: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "TokenHasher([REDACTED])" }
    public var debugDescription: String { description }
    /// 토큰 평문 접두사(식별·실수 노출 시 스캐너가 잡기 쉽도록). 예: `swr_AbC...`.
    public static let plaintextPrefix = "swr_"
    public static let serviceCredentialPrefix = "swr_sa_"
    public static let trustedPublishCredentialPrefix = "swr_tp_"

    private let pepper: String

    /// - Throws: pepper가 비어 있으면 ``TokenHasherError/missingPepper``(fail-closed — pepper 없는 해시 금지).
    public init(pepper: String) throws {
        guard !pepper.isEmpty else { throw TokenHasherError.missingPepper }
        self.pepper = pepper
    }

    /// 암호학적으로 안전한 새 토큰을 만든다. 반환 `plaintext`는 1회만 노출하고 저장하지 않는다; `hash`만 저장한다.
    public func generate() -> (plaintext: String, hash: String) {
        generate(prefix: Self.plaintextPrefix)
    }

    public func generateServiceCredential() -> (plaintext: String, hash: String) {
        generate(prefix: Self.serviceCredentialPrefix)
    }

    public func generateTrustedPublishCredential() -> (plaintext: String, hash: String) {
        generate(prefix: Self.trustedPublishCredentialPrefix)
    }

    private func generate(prefix: String) -> (plaintext: String, hash: String) {
        let randomBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }
        let plaintext = prefix + Self.base64URL(randomBytes)
        return (plaintext, hash(plaintext))
    }

    /// `SHA-256(plaintext + pepper)`의 소문자 hex(64자). `Token.tokenHash` CHECK 정규식 `^[0-9a-f]{64}$`와 호환.
    public func hash(_ plaintext: String) -> String {
        SHA256.hash(data: Data((plaintext + pepper).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Domain-separated HKDF key; pepper stays private to this type.
    public func sealTOTP(_ secret: Data, userID: UUID) throws -> Data {
        let box = try AES.GCM.seal(secret, using: totpKey(), authenticating: Data(userID.uuidString.utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openTOTP(_ encrypted: Data, userID: UUID) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: totpKey(),
                         authenticating: Data(userID.uuidString.utf8))
    }

    private func totpKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
                              salt: Data("swiftregistry.totp.v1".utf8),
                              info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    /// HMAC signing keys must be recoverable; bind ciphertext to this webhook and a separate HKDF domain.
    public func sealWebhook(_ secret: Data, webhookID: UUID) throws -> Data {
        let box = try AES.GCM.seal(secret, using: webhookKey(), authenticating: Data(webhookID.uuidString.utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openWebhook(_ encrypted: Data, webhookID: UUID) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: webhookKey(),
                         authenticating: Data(webhookID.uuidString.utf8))
    }

    private func webhookKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
            salt: Data("swiftregistry.webhook.v1".utf8), info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    public func sealSSO(_ secret: Data, organizationID: UUID) throws -> Data {
        let box = try AES.GCM.seal(secret, using: ssoKey(), authenticating: Data(organizationID.uuidString.utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openSSO(_ encrypted: Data, organizationID: UUID) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: ssoKey(),
                         authenticating: Data(organizationID.uuidString.utf8))
    }

    private func ssoKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
            salt: Data("swiftregistry.sso.v1".utf8), info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    public func sealSocialLogin(_ context: Data, attemptID: UUID, provider: SocialLoginProvider) throws -> Data {
        let box = try AES.GCM.seal(context, using: socialLoginKey(),
                                   authenticating: Data("\(provider.rawValue):\(attemptID.uuidString)".utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openSocialLogin(_ encrypted: Data, attemptID: UUID, provider: SocialLoginProvider) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: socialLoginKey(),
                         authenticating: Data("\(provider.rawValue):\(attemptID.uuidString)".utf8))
    }

    private func socialLoginKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
                              salt: Data("swiftregistry.social-login.v1".utf8), info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    /// Purpose and owner are authenticated separately from the encrypted action payload.
    public func sealAccountChallenge(_ context: Data, challengeID: UUID, userID: UUID, purpose: AccountChallengePurpose) throws -> Data {
        let box = try AES.GCM.seal(context, using: accountChallengeKey(),
            authenticating: Data("\(purpose.rawValue):\(userID.uuidString):\(challengeID.uuidString)".utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openAccountChallenge(_ encrypted: Data, challengeID: UUID, userID: UUID, purpose: AccountChallengePurpose) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: accountChallengeKey(),
            authenticating: Data("\(purpose.rawValue):\(userID.uuidString):\(challengeID.uuidString)".utf8))
    }

    private func accountChallengeKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
            salt: Data("swiftregistry.account-challenge.v1".utf8), info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    public func sealOperatorChallenge(_ context: Data, challengeID: UUID, operatorID: UUID?, purpose: OperatorChallengePurpose) throws -> Data {
        let aad = "\(purpose.rawValue):\(operatorID?.uuidString ?? "anonymous"):\(challengeID.uuidString)"
        let box = try AES.GCM.seal(context, using: operatorChallengeKey(), authenticating: Data(aad.utf8))
        guard let combined = box.combined else { throw TokenHasherError.missingPepper }
        return combined
    }

    public func openOperatorChallenge(_ encrypted: Data, challengeID: UUID, operatorID: UUID?, purpose: OperatorChallengePurpose) throws -> Data {
        let aad = "\(purpose.rawValue):\(operatorID?.uuidString ?? "anonymous"):\(challengeID.uuidString)"
        return try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: operatorChallengeKey(), authenticating: Data(aad.utf8))
    }

    private func operatorChallengeKey() -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pepper.utf8)),
            salt: Data("swiftregistry.operator-challenge.v1".utf8), info: Data("AES-256-GCM".utf8), outputByteCount: 32)
    }

    /// Domain-separated, session-bound signed double-submit token.
    public func csrfToken(sessionToken: String, nonce: String) -> String {
        let message = "swiftregistry.csrf.v1:\(sessionToken.utf8.count):\(sessionToken):\(nonce)"
        let tag = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(pepper.utf8)))
            .map { String(format: "%02x", $0) }.joined()
        return nonce + "." + tag
    }

    public func verifiesCSRFToken(_ token: String, sessionToken: String) -> Bool {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, (32...64).contains(parts[0].utf8.count),
              parts[0].utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else { return false }
        return Self.constantTimeEquals(token, csrfToken(sessionToken: sessionToken, nonce: String(parts[0])))
    }

    /// 상수시간 바이트 비교(내용 비노출, **길이만** 노출 — 표준 crypto 라이브러리와 동일, hex 길이는 항상 64).
    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8), rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for index in lhs.indices { diff |= lhs[index] ^ rhs[index] }
        return diff == 0
    }

    /// URL-safe base64(패딩 제거). 토큰 평문에 `+`/`/`/`=`가 없도록 한다(netrc/헤더 안전).
    static func base64URL(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// ``TokenHasher`` 구성 실패 사유.
public enum TokenHasherError: Error, Equatable, Sendable, CustomStringConvertible {
    /// pepper(`TOKEN_HASH_PEPPER`)가 비어 있음 — pepper 없는 토큰 해시는 금지(fail-closed).
    case missingPepper

    public var description: String {
        switch self {
        case .missingPepper:
            return "TOKEN_HASH_PEPPER가 설정되지 않았습니다 — 토큰 해시에는 pepper가 필요합니다."
        }
    }
}
