import Foundation

/// 스토어는 조직 멤버십과 owner 쓰기를 강제한다. 비인가·다른 조직 리소스는 404.
protocol SigningManaging: Sendable {
    func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> SigningCertificateResponse
    func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse]
    func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse
    func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse
    func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse]
    func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse
    func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse
}

enum SigningStoreError: Error, Sendable, Equatable { case notFound, conflict, invalidInput }
