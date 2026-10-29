import Foundation
import RegistryCore

/// 스토어는 조직 멤버십과 owner 쓰기를 강제한다. 비인가·다른 조직 리소스는 404.
/// 모든 쓰기는 필수 감사 이벤트와 같은 트랜잭션으로 저장하며, 감사 저장 실패 시 변경도 롤백한다.
protocol SigningManaging: Sendable {
    /// 요청 본문·경로 값을 해석하기 **전에** 부르는 권한 확인. 멤버가 아니거나(쓰기라면 owner 가 아니거나) 다른 조직이면
    /// notFound — 입력이 틀렸다는 응답(400·422)이 권한 없는 호출자에게 먼저 나가지 않게 한다. 각 작업은 자기 트랜잭션
    /// 안에서 권한을 다시 확인한다(이 호출과 작업 사이에 권한이 바뀔 수 있다).
    func requireAccess(org: UUID, caller: UUID, write: Bool) async throws
    /// 같은 서명자(같은 인증서 지문)를 다른 묶음으로 다시 올리면 저장된 묶음을 바꾼다(`replaced == true`) — 처음에 리프만
    /// 올린 서명자에 중간 인증서를 보탤 수 있어야 한다. 묶음까지 같으면 conflict.
    func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> (response: SigningCertificateResponse, replaced: Bool)
    func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse]
    /// 상태는 키 단위다 — 같은 공개키 지문을 가진 그 조직의 모든 행에 적용한다.
    func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse
    func createCertificateRequest(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> SigningCertificateRequestResponse
    func certificateRequests(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateRequestResponse]
    func decideCertificateRequest(org: UUID, caller: UUID, id: UUID, decision: SigningApprovalStatus) async throws -> SigningCertificateRequestResponse
    func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse
    func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse]
    func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse
    func signingPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy?
    /// 정책 변경과 필수 감사 이벤트를 같은 트랜잭션으로 저장한다. 감사 실패는 변경을 롤백한다.
    func updateSigningPolicy(org: UUID, caller: UUID, scope: String, name: String, input: SigningPolicyInput) async throws -> AllowedSignerPolicy
    /// 기존 정책을 삭제할 때 필수 감사 이벤트도 저장한다. 이미 없으면 새 이벤트를 만들지 않는다.
    func deleteSigningPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy?
    func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse
}

enum SigningStoreError: Error, Sendable, Equatable { case notFound, conflict, invalidInput, limitExceeded }
