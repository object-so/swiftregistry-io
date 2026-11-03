import Crypto
import Foundation
import SwiftASN1
import X509

/// 발급 키는 서버 파일에서만 읽는다. 설명과 오류에는 키/경로/CSR 원문을 포함하지 않는다.
public struct RegistryCA: Sendable {
    public enum Failure: Error, Equatable { case unavailable, invalidCSR, unsupportedKey, invalidConfiguration }
    public let certificate: Certificate
    public let previousCertificates: [Certificate]
    private let key: P256.Signing.PrivateKey
    public var id: String { get throws { try CertificateVerifier.fingerprint(certificate) } }
    public var version: String { String(describing: certificate.serialNumber) }

    public init(key: P256.Signing.PrivateKey, certificate: Certificate, previousCertificates: [Certificate] = []) throws {
        guard Certificate.PublicKey(key.publicKey) == certificate.publicKey,
              case .isCertificateAuthority = try certificate.extensions.basicConstraints,
              try certificate.extensions.keyUsage?.keyCertSign != false else { throw Failure.invalidConfiguration }
        for previous in previousCertificates { _ = try TrustRoot(name: "Registry CA", certificate: previous) }
        self.key = key; self.certificate = certificate; self.previousCertificates = previousCertificates
    }

    public static func load(environment: [String: String]) throws -> RegistryCA {
        guard let keyPath = environment["SIGNING_CA_KEY_FILE"], let certPath = environment["SIGNING_CA_CERT_FILE"],
              !keyPath.isEmpty, !certPath.isEmpty else { throw Failure.unavailable }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: keyPath)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let permissions = attributes[.posixPermissions] as? NSNumber,
                  permissions.intValue & 0o222 == 0 else { throw Failure.invalidConfiguration }
            let key = try P256.Signing.PrivateKey(pemRepresentation: String(contentsOfFile: keyPath, encoding: .utf8))
            let certificate = try Certificate(pemEncoded: String(contentsOfFile: certPath, encoding: .utf8))
            let previous = try environment["SIGNING_CA_PREVIOUS_CERTS_FILE"].map {
                try CertificateVerifier.certificates(pemBundle: String(contentsOfFile: $0, encoding: .utf8))
            } ?? []
            return try RegistryCA(key: key, certificate: certificate, previousCertificates: previous)
        } catch { throw Failure.invalidConfiguration }
    }

    public func issue(csrPEM: String, orgSlug: String, orgName: String, now: Date = Date()) throws -> Certificate {
        guard csrPEM.utf8.count <= 65_536, !csrPEM.contains("PRIVATE KEY") else { throw Failure.invalidCSR }
        let csr: CertificateSigningRequest
        do { csr = try CertificateSigningRequest(pemEncoded: csrPEM) }
        catch { throw Failure.invalidCSR }
        guard csr.publicKey.isValidSignature(csr.signature, for: csr) else { throw Failure.invalidCSR }
        guard Self.supportsKey(csr.publicKey) else { throw Failure.unsupportedKey }
        let expires = now.addingTimeInterval(365 * 24 * 60 * 60)
        guard certificate.notValidBefore <= now, certificate.notValidAfter >= expires else { throw Failure.unavailable }
        var random = SystemRandomNumberGenerator()
        var serial = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) }
        serial[0] = (serial[0] & 0x7f) | 0x01
        return try Certificate(version: .v3, serialNumber: .init(bytes: serial), publicKey: csr.publicKey,
            notValidBefore: now, notValidAfter: expires, issuer: certificate.subject,
            subject: DistinguishedName { CommonName("\(orgSlug) package signing"); OrganizationName(orgName) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try Critical(ExtendedKeyUsage([.codeSigning]))
            }, issuerPrivateKey: .init(key))
    }

    public static func supportsSigningKey(_ certificate: Certificate) -> Bool { supportsKey(certificate.publicKey) }

    /// 발급 대상 키는 P-256만 허용한다(기존 서명 검증 경로와 같은 알고리즘).
    static func supportsKey(_ key: Certificate.PublicKey) -> Bool { P256.Signing.PublicKey(key) != nil }
}
