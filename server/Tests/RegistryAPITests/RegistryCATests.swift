import Crypto
import Foundation
import Testing
import XCTest
@_spi(CMS) import X509
@testable import RegistryCore
@testable import RegistryAPI
import RegistryTestSupport

struct RegistryCATestFixture {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)
    let key: P256.Signing.PrivateKey
    let ca: RegistryCA
    init(previous: [Certificate] = []) throws {
        let key = P256.Signing.PrivateKey()
        let subject = try DistinguishedName { CommonName("Test Registry CA") }
        let certificate = try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: Self.now.addingTimeInterval(-60), notValidAfter: Self.now.addingTimeInterval(10 * 365 * 86400),
            issuer: subject, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: nil))
                Critical(KeyUsage(keyCertSign: true, cRLSign: true))
            }, issuerPrivateKey: .init(key))
        self.key = key
        ca = try RegistryCA(key: key, certificate: certificate, previousCertificates: previous)
    }
    static func csr(key: P256.Signing.PrivateKey = .init()) throws -> CertificateSigningRequest {
        try CertificateSigningRequest(version: .v1,
            subject: DistinguishedName { CommonName("other-org package signing"); OrganizationName("Other Org") },
            privateKey: .init(key), attributes: .init())
    }
}

@Suite("레지스트리 CA — 파일 없이 런타임 키 생성")
struct RegistryCATests {
    @Test func fixedSubjectLifetimeEKUAndIdentity() throws {
        let fixture = try RegistryCATestFixture()
        let csr = try RegistryCATestFixture.csr()
        let certificate = try fixture.ca.issue(csrPEM: csr.serializeAsPEM().pemString,
            orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now)
        let expected = try DistinguishedName { CommonName("acme package signing"); OrganizationName("Acme") }
        #expect(certificate.subject == expected)
        #expect(certificate.publicKey == csr.publicKey)
        #expect(certificate.notValidAfter.timeIntervalSince(certificate.notValidBefore) == 365 * 86400)
        #expect(try certificate.extensions.extendedKeyUsage?.contains(.codeSigning) == true)
        #expect(fixture.ca.certificate.publicKey.isValidSignature(certificate.signature, for: certificate))
        #expect(try fixture.ca.id == CertificateVerifier.fingerprint(fixture.ca.certificate))
        #expect(fixture.ca.version == String(describing: fixture.ca.certificate.serialNumber))
        let second = try fixture.ca.issue(csrPEM: csr.serializeAsPEM().pemString, orgSlug: "other", orgName: "Other", now: RegistryCATestFixture.now)
        #expect(certificate.serialNumber != second.serialNumber)
        #expect(certificate.subject != second.subject)
    }

    @Test func rejectsMalformedForgedAndUnsupportedCSR() throws {
        let fixture = try RegistryCATestFixture()
        #expect(throws: RegistryCA.Failure.invalidCSR) { try fixture.ca.issue(csrPEM: "invalid", orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now) }
        let original = try RegistryCATestFixture.csr()
        let forged = try CertificateSigningRequest(version: .v1, subject: original.subject,
            publicKey: .init(P256.Signing.PrivateKey().publicKey), attributes: original.attributes,
            signatureAlgorithm: original.signatureAlgorithm, signature: original.signature)
        #expect(throws: RegistryCA.Failure.invalidCSR) { try fixture.ca.issue(csrPEM: forged.serializeAsPEM().pemString, orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now) }
        let unsupported = try CertificateSigningRequest(version: .v1, subject: original.subject,
            privateKey: .init(P384.Signing.PrivateKey()), attributes: .init())
        #expect(throws: RegistryCA.Failure.unsupportedKey) { try fixture.ca.issue(csrPEM: unsupported.serializeAsPEM().pemString, orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now) }
    }

    @Test func rejectsRSAKeysOfAnySize() throws {
        // 공개키만 런타임 구성한다. 개인키/키 파일/외부 프로세스는 필요하지 않다.
        func der(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] {
            let length = bytes.count
            let encoded: [UInt8] = length < 128 ? [UInt8(length)] : length < 256 ? [0x81, UInt8(length)] : [0x82, UInt8(length >> 8), UInt8(length & 255)]
            return [tag] + encoded + bytes
        }
        func publicKey(bits: Int) throws -> Certificate.PublicKey {
            let modulus = der(0x02, [0] + Array(repeating: 0xff, count: bits / 8))
            let rsa = der(0x30, modulus + [0x02, 0x03, 0x01, 0x00, 0x01])
            let algorithm: [UInt8] = [0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00]
            return try Certificate.PublicKey(derEncoded: der(0x30, algorithm + der(0x03, [0] + rsa)))
        }
        // X509가 약한 키를 파싱 단계에서 거부하는 버전도 허용한다.
        if let weak = try? publicKey(bits: 1024) { #expect(!RegistryCA.supportsKey(weak)) }
        // 발급은 P-256만 허용한다(게시 서명 검증과 같은 알고리즘).
        #expect(!RegistryCA.supportsKey(try publicKey(bits: 2048)))
    }

    @Test func absentConfigurationDisablesIssuanceWithoutReadingFiles() {
        #expect(throws: RegistryCA.Failure.unavailable) { try RegistryCA.load(environment: [:]) }
        #expect(throws: RegistryCA.Failure.unavailable) { try RegistryCA.load(environment: ["SIGNING_CA_CERT_FILE": "unused"]) }
    }

    @Test func previousCAAcceptsOldSignatureAndRevocationRejectsIt() async throws {
        let previous = try RegistryCATestFixture()
        let current = try RegistryCATestFixture(previous: [previous.ca.certificate])
        let publisher = P256.Signing.PrivateKey()
        let csr = try RegistryCATestFixture.csr(key: publisher)
        let oldLeaf = try previous.ca.issue(csrPEM: csr.serializeAsPEM().pemString, orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now)
        let newLeaf = try current.ca.issue(csrPEM: csr.serializeAsPEM().pemString, orgSlug: "acme", orgName: "Acme", now: RegistryCATestFixture.now)
        #expect(current.ca.certificate.publicKey.isValidSignature(newLeaf.signature, for: newLeaf))
        let data: [UInt8] = [1, 2, 3]
        let signature = try CMS.sign(Data(data), signatureAlgorithm: .ecdsaWithSHA256, additionalIntermediateCertificates: [],
            certificate: oldLeaf, privateKey: .init(publisher), signingTime: RegistryCATestFixture.now, detached: true)
        let roots = try ([current.ca.certificate] + current.ca.previousCertificates).map { try TrustRoot(name: "CA", certificate: $0) }
        let valid = try await PackageSignatureVerifier().verify(format: "cms-1.0.0", signatureBytes: signature, dataBytes: data,
            trustRoots: roots, statusOf: { _ in .active }, validationTime: RegistryCATestFixture.now, expiryWarningInterval: 0)
        #expect(valid.isAccepted)
        let revoked = try await PackageSignatureVerifier().verify(format: "cms-1.0.0", signatureBytes: signature, dataBytes: data,
            trustRoots: roots, statusOf: { _ in .revoked }, validationTime: RegistryCATestFixture.now, expiryWarningInterval: 0)
        #expect(!revoked.isAccepted)
        #expect(revoked.certificateDecision == .revoked)
    }
}

final class RegistryCASecurityTests: XCTestCase {
    func testRenamedCurrentAndPreviousRegistryCARootsRequireActiveOrganizationKey() async throws {
        let previous = try RegistryCATestFixture()
        let current = try RegistryCATestFixture(previous: [previous.ca.certificate])
        for issuer in [previous, current] {
            let key = P256.Signing.PrivateKey()
            let csr = try RegistryCATestFixture.csr(key: key)
            let leaf = try issuer.ca.issue(csrPEM: csr.serializeAsPEM().pemString, orgSlug: "other", orgName: "Other", now: RegistryCATestFixture.now)
            let signer = try SigningCertificate(certificate: leaf, kind: .publisherSignature, statusOf: { _ in .active })
            let data: [UInt8] = [1, 2, 3]
            let signature = try CMS.sign(Data(data), signatureAlgorithm: .ecdsaWithSHA256, additionalIntermediateCertificates: [],
                certificate: leaf, privateKey: .init(key), signingTime: RegistryCATestFixture.now, detached: true)
            let renamed = try TrustRoot(name: "Custom root", certificate: issuer.ca.certificate)
            let accepted = try await PackageSignatureVerifier().verify(format: "cms-1.0.0", signatureBytes: signature, dataBytes: data,
                trustRoots: [renamed], statusOf: { _ in .active }, validationTime: RegistryCATestFixture.now, expiryWarningInterval: 0)
            XCTAssertTrue(accepted.isAccepted)
            for status in [nil, .blocked, .revoked, .active] as [SigningCertificateStatus?] {
                let statuses = status.map { [signer.publicKeyFingerprint: $0] } ?? [:]
                let allowed = try await PublishController.registrySignerAllowed(signer, registryCA: current.ca, trustRoots: [renamed],
                    signature: signature, data: data, validationTime: RegistryCATestFixture.now, keyStatuses: statuses)
                XCTAssertEqual(allowed, status == .active)
                // CA config removed: roots stored by approveCA still require an active organization key.
                let stored = try TrustRoot(name: "Registry CA stored", certificate: issuer.ca.certificate)
                let withoutConfig = try await PublishController.registrySignerAllowed(signer, registryCA: nil, trustRoots: [stored],
                    signature: signature, data: data, validationTime: RegistryCATestFixture.now, keyStatuses: statuses)
                XCTAssertEqual(withoutConfig, status == .active)
            }
        }
    }
}
