import Foundation
import RegistryCore

/// 인가는 스토어가 트랜잭션 내 멤버십 읽기로 강제한다. 비인가/cross-tenant는 404.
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

    func connection() throws -> JFrogConfigGenerator.Connection {
        try .init(baseURL: baseURL, authReference: JFrogAuthReferenceDTO(kind: authReferenceKind, identifier: authReferenceValue).reference())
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
