import Vapor
import RegistryCore

struct JFrogAuthReferenceDTO: Content, Equatable {
    let kind: String
    let identifier: String

    func reference() throws -> JFrogAuthReference {
        switch kind {
        case "environmentVariable": return .environmentVariable(identifier)
        case "keychainReference": return .keychainReference(identifier)
        default: throw JFrogStoreError.invalidInput
        }
    }
}

struct JFrogInput: Content {
    let name: String
    let baseURL: String
    let repositoryKey: String
    let storeType: JFrogStoreType
    let authReference: JFrogAuthReferenceDTO

    func model(org: UUID) throws -> JFrogIntegration {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw JFrogStoreError.invalidInput
        }
        do {
            return try JFrogIntegration(organizationID: org, name: name, baseURL: baseURL,
                                       repositoryKey: repositoryKey, storeType: storeType, authReference: authReference.reference())
        } catch { throw JFrogStoreError.invalidInput }
    }
}

struct JFrogPatch: Content {
    let name: String?
    let baseURL: String?
    let repositoryKey: String?
    let storeType: JFrogStoreType?
    let authReference: JFrogAuthReferenceDTO?

    func merging(_ model: JFrogIntegration) -> JFrogInput {
        JFrogInput(name: name ?? model.name, baseURL: baseURL ?? model.baseURL,
                   repositoryKey: repositoryKey ?? model.repositoryKey, storeType: storeType ?? model.storeType,
                   authReference: authReference ?? .init(kind: model.authReferenceKind, identifier: model.authReferenceValue))
    }
}

struct JFrogResponse: Content {
    let id: UUID
    let organizationID: UUID
    let name: String
    let baseURL: String
    let repositoryKey: String
    let storeType: JFrogStoreType
    let authReference: JFrogAuthReferenceDTO
    let createdAt: String?
    let updatedAt: String?

    init(_ summary: JFrogSummary) {
        id = summary.id; organizationID = summary.organizationID; name = summary.name
        baseURL = summary.baseURL; repositoryKey = summary.repositoryKey; storeType = summary.storeType
        authReference = .init(kind: summary.authReferenceKind, identifier: summary.authReferenceValue)
        createdAt = TokenController.iso8601(summary.createdAt); updatedAt = TokenController.iso8601(summary.updatedAt)
    }
}

struct JFrogProbeRequest: Content { let token: String? }
struct JFrogSyncResponse: Content { let state: JFrogSyncState }
