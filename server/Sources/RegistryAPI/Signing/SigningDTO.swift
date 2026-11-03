import Foundation
import RegistryCore
import Vapor

struct SigningCertificateInput: Content {
    let pem: String
    let kind: String
}

struct SigningCertificatePatch: Content { let status: String }

struct SigningTrustRootInput: Content {
    let name: String
    let pem: String?
    let der: String?

    init(name: String, pem: String?, der: String?) {
        self.name = name; self.pem = pem; self.der = der
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        guard values.contains(.pem) != values.contains(.der) else {
            throw SigningStoreError.invalidInput
        }
        pem = values.contains(.pem) ? try values.decode(String.self, forKey: .pem) : nil
        der = values.contains(.der) ? try values.decode(String.self, forKey: .der) : nil
    }

    func root() throws -> TrustRoot {
        // 이름은 감사 기록의 detail 로 들어간다 — C0·DEL 뿐 아니라 U+0085·U+2028·U+2029 같은 줄 구분자도 막는다
        // (토큰 이름과 같은 기준).
        guard name.unicodeScalars.count <= 100,
              name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil,
              (pem == nil) != (der == nil) else { throw SigningStoreError.invalidInput }
        do {
            if let pem {
                guard pem.utf8.count <= SigningValidation.maxCertificateBytes else { throw SigningStoreError.invalidInput }
                return try TrustRoot(name: name, pemEncoded: pem)
            }
            guard let der, der.utf8.count <= SigningValidation.maxCertificateBytes,
                  let bytes = Data(base64Encoded: der), !bytes.isEmpty else { throw SigningStoreError.invalidInput }
            return try TrustRoot(name: name, derEncoded: Array(bytes))
        } catch { throw SigningStoreError.invalidInput }
    }
}

struct SigningDiagnostic: Content, Sendable {
    let severity: String
    let title: String
    let detail: String?
    init(_ item: DiagnosticItem) {
        severity = item.severity.rawValue; title = item.title; detail = item.detail
    }
}

struct SigningCertificateResponse: Content, Sendable {
    let id: UUID
    let organizationID: UUID
    let fingerprint: String
    let publicKeyFingerprint: String
    let subject: String
    let issuer: String
    let notBefore: String
    let notAfter: String
    let status: String
    let kind: String
    let pem: String
    let createdAt: String?
    let decision: String
    let diagnostic: SigningDiagnostic
    let serial: String
    let eku: [String]
    let chain: [String]
    var approvalStatus: String
    struct SignedRelease: Content, Sendable { let scope: String; let name: String; let version: String }
    var signedReleases: [SignedRelease] = []

    init(_ model: SigningCertificateRecord, signer: SigningCertificate, result: CertificateVerificationResult) throws {
        let metadata = try CertificateMetadata(pem: model.pem)
        serial = metadata.serial; eku = metadata.eku; chain = metadata.chain
        approvalStatus = signer.status.rawValue
        id = try model.requireID(); organizationID = model.$organization.id
        fingerprint = signer.fingerprint; publicKeyFingerprint = signer.publicKeyFingerprint
        subject = signer.subject; issuer = signer.issuer
        notBefore = TokenController.iso8601(signer.notBefore)!
        notAfter = TokenController.iso8601(signer.notAfter)!
        status = signer.status.rawValue; kind = signer.kind.rawValue; pem = model.pem
        createdAt = TokenController.iso8601(model.createdAt)
        decision = result.decision.rawValue; diagnostic = SigningDiagnostic(result.diagnostic)
    }
}

struct SigningTrustRootResponse: Content, Sendable {
    let id: UUID
    let organizationID: UUID
    let name: String
    let fingerprint: String
    let der: String
    let subject: String
    let notBefore: String
    let notAfter: String
    let createdAt: String?

    init(_ model: SigningTrustRootRecord) throws {
        id = try model.requireID(); organizationID = model.$organization.id
        name = model.name; fingerprint = model.fingerprint; der = model.der.base64EncodedString()
        subject = model.subject; notBefore = TokenController.iso8601(model.notBefore)!
        notAfter = TokenController.iso8601(model.notAfter)!; createdAt = TokenController.iso8601(model.createdAt)
    }
}

struct ReleaseSignatureResponse: Content, Sendable {
    struct Signature: Content, Sendable {
        let present: Bool
        let format: String?
        var signerFingerprint: String? = nil
        var signerPublicKeyFingerprint: String? = nil
        var signerSubject: String? = nil
    }
    // 레지스트리 증명은 별도로 제공하지 않는다.
    let publisherSignature: Signature
    let registryAttestation: Signature

    init(_ record: ReleaseSignatureRecord? = nil) {
        publisherSignature = Signature(present: record != nil, format: record?.format, signerFingerprint: record?.signerFingerprint,
                                       signerPublicKeyFingerprint: record?.signerPublicKeyFingerprint, signerSubject: record?.signerSubject)
        registryAttestation = Signature(present: false, format: nil)
    }
}

/// 검증 시각과 만료 임박 기준은 스토어 구성에서 주입한다.
struct SigningValidation: Sendable {
    static let maxCertificateBytes = 65_536
    var now: @Sendable () -> Date = { Date() }
    var expiryWarningInterval: TimeInterval = 30 * 24 * 60 * 60

    /// 조직당 상한. 목록은 행마다 체인 검증을 하므로 개수가 곧 요청 한 번의 비용이다.
    /// ponytail: 페이지네이션 없이 상한으로 막는다 — 상한을 올려야 하면 그때 목록을 나눈다.
    var maxCertificatesPerOrganization = 200
    var maxTrustRootsPerOrganization = 50

    static func keyStatus(_ statuses: [String]) -> SigningCertificateStatus {
        if statuses.contains("blocked") { return .blocked }
        if statuses.contains("revoked") { return .revoked }
        return .active
    }

    /// 요청 한 번에 한 번만 만드는 검증 재료: 키별 상태와 해석해 둔 신뢰 루트. 행마다 전체 목록을 다시 훑거나 루트를
    /// 다시 해석하지 않는다.
    struct Material: Sendable {
        let keyStatuses: [String: SigningCertificateStatus]
        let anchors: [TrustRoot]

        init(certificates: [SigningCertificateRecord], roots: [SigningTrustRootRecord]) throws {
            keyStatuses = Dictionary(grouping: certificates, by: \.publicKeyFingerprint).mapValues { SigningValidation.keyStatus($0.map(\.status)) }
            anchors = try roots.map { try TrustRoot(name: $0.name, derEncoded: Array($0.der)) }
        }
    }

    func verify(pem: String, kind: String, material: Material) async throws -> (SigningCertificate, CertificateVerificationResult) {
        guard pem.utf8.count <= Self.maxCertificateBytes, let kind = SignatureKind(rawValue: kind) else {
            throw SigningStoreError.invalidInput
        }
        // `pem` 은 묶음일 수 있다: 첫 인증서가 서명자, 나머지는 중간 인증서(``CertificateVerifier/certificates(pemBundle:maxCount:)``).
        let bundle: (signer: SigningCertificate, intermediates: [SigningCertificate.Intermediate])
        do {
            let parsed = try CertificateVerifier.certificates(pemBundle: pem)
            bundle = try (SigningCertificate(certificate: parsed[0], kind: kind) { key in material.keyStatuses[key] ?? .active },
                          Array(parsed.dropFirst()))
        } catch { throw SigningStoreError.invalidInput }
        let (signer, intermediates) = bundle
        let time = now()
        // 폐기 판정이 용도 검사를 가리지 않도록 업로드의 코드 서명 용도를 먼저 Core 에서 검사한다.
        let active = try SigningCertificate(certificate: signer.certificate, kind: kind) { _ in .active }
        let result = await CertificateVerifier().verify(active, trustRoots: material.anchors, intermediates: intermediates,
                                                        validationTime: time, expiryWarningInterval: expiryWarningInterval)
        guard result.decision != .notCodeSigningCertificate else { throw SigningStoreError.invalidInput }
        if signer.status == .active { return (signer, result) }
        return await (signer, CertificateVerifier().verify(signer, trustRoots: material.anchors, intermediates: intermediates,
                                                          validationTime: time, expiryWarningInterval: expiryWarningInterval))
    }
}
