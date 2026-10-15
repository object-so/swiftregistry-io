import Foundation
import RegistryCore

/// 인가는 스토어가 트랜잭션 내 멤버십 읽기로 강제한다. 비인가/cross-tenant는 404.
/// 설정 쓰기와 필수 감사 이벤트는 같은 트랜잭션으로 저장하며, 감사 실패 시 설정도 롤백한다.
protocol JFrogManaging: Sendable {
    func create(org: UUID, caller: UUID, input: JFrogInput) async throws -> JFrogSummary
    func list(org: UUID, caller: UUID) async throws -> [JFrogSummary]
    func get(org: UUID, caller: UUID, id: UUID, ownerOnly: Bool) async throws -> JFrogSummary
    func update(org: UUID, caller: UUID, id: UUID, input: JFrogPatch) async throws -> JFrogSummary
    func delete(org: UUID, caller: UUID, id: UUID) async throws
}

struct JFrogSummary: Sendable, Equatable {
    let id: UUID
    let organizationID: UUID
    let name: String
    let baseURL: String
    let repositoryKey: String
    let storeType: JFrogStoreType
    let authReferenceKind: String
    let authReferenceValue: String
    let createdAt: Date?
    let updatedAt: Date?

    /// 저장된 통합으로 생성기 입력을 만든다. API 로는 만들 수 없는 종류(`serverSecretID`)가 저장돼 있어도 조회·미리보기는
    /// 되어야 하므로, 요청용 변환(``JFrogAuthReferenceDTO/reference()``)이 아니라 저장된 세 종류를 모두 받는다.
    func connection() throws -> JFrogConfigGenerator.Connection {
        let reference: JFrogAuthReference
        switch authReferenceKind {
        case "environmentVariable": reference = .environmentVariable(authReferenceValue)
        case "keychainReference": reference = .keychainReference(authReferenceValue)
        case "serverSecretID": reference = .serverSecretID(authReferenceValue)
        default: throw JFrogStoreError.invalidInput
        }
        return try .init(baseURL: baseURL, authReference: reference)
    }

    init(_ model: JFrogIntegration) throws {
        id = try model.requireID(); organizationID = model.$organization.id
        name = model.name; baseURL = model.baseURL; repositoryKey = model.repositoryKey
        storeType = model.storeType; authReferenceKind = model.authReferenceKind
        authReferenceValue = model.authReferenceValue; createdAt = model.createdAt; updatedAt = model.updatedAt
    }
}

enum JFrogStoreError: Error, Sendable, Equatable {
    case notFound, nameTaken, invalidInput
}
