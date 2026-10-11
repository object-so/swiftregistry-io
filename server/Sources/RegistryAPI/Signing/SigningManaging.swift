import Foundation

/// 스토어는 조직 멤버십과 owner 쓰기를 강제한다. 비인가·다른 조직 리소스는 404.
protocol SigningManaging: Sendable {
    /// 같은 서명자(같은 인증서 지문)를 다른 묶음으로 다시 올리면 저장된 묶음을 바꾼다(`replaced == true`) — 처음에 리프만
    /// 올린 서명자에 중간 인증서를 보탤 수 있어야 한다. 묶음까지 같으면 conflict.
    func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> (response: SigningCertificateResponse, replaced: Bool)
    func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse]
    /// 상태는 키 단위다 — 같은 공개키 지문을 가진 그 조직의 모든 행에 적용한다.
    func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse
    func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse
    func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse]
    func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse
    func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse
}

enum SigningStoreError: Error, Sendable, Equatable { case notFound, conflict, invalidInput }
