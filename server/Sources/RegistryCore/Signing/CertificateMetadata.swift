import Foundation
import X509

public struct CertificateMetadata: Sendable {
    public let serial: String
    public let issuer: String
    public let eku: [String]
    public let chain: [String]
    public init(pem: String) throws {
        let certificates = try CertificateVerifier.certificates(pemBundle: pem)
        let certificate = certificates[0]
        serial = String(describing: certificate.serialNumber)
        issuer = String(describing: certificate.issuer)
        eku = try certificate.extensions.extendedKeyUsage?.map { $0 == .codeSigning ? "codeSigning" : String(describing: $0) } ?? []
        chain = certificates.map { String(describing: $0.subject) }
    }
}
