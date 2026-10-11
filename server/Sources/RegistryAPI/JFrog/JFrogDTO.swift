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
    static let maxNameLength = 100
    let name: String
    let baseURL: String
    let repositoryKey: String
    let storeType: JFrogStoreType
    let authReference: JFrogAuthReferenceDTO

    /// - Parameter stored: 수정 요청이 인증 참조를 바꾸지 않을 때 넘기는 **이미 저장된 참조**. API 로는 만들 수 없는
    ///   종류(`serverSecretID`)가 저장돼 있어도, 다른 필드만 고치는 요청이 그 종류 때문에 거부되지 않게 한다.
    func model(org: UUID, keeping stored: JFrogAuthReference? = nil) throws -> JFrogIntegration {
        // 이름은 (organization_id, name) 유일 인덱스에 들어간다. 길이를 제한하지 않으면 인덱스 항목 한도를 넘는
        // 값이 DB 오류(유일 위반이 아닌)로 실패해 500 이 된다.
        // 길이는 **유니코드 스칼라** 단위로 센다(계약의 maxLength 와 같은 단위). `String.count` 는 사용자가 보는
        // 글자 단위라, 결합 문자를 수천 개 붙인 이름이 «1글자»로 통과한다.
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= Self.maxNameLength,
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw JFrogStoreError.invalidInput
        }
        do {
            return try JFrogIntegration(organizationID: org, name: name, baseURL: baseURL,
                                       repositoryKey: repositoryKey, storeType: storeType,
                                       authReference: stored ?? authReference.reference())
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
