import Fluent
import SQLKit
import RegistryCore
import Foundation

struct FluentJFrogStore: JFrogManaging {
    let database: any Database
    var clientIP: String? = nil

    func create(org: UUID, caller: UUID, input: JFrogInput) async throws -> JFrogSummary {
        try await database.transaction { tx in
            try await Self.authorizeOwnerWrite(tx, org: org, caller: caller)
            let model = try input.model(org: org)
            try await Self.save(model, on: tx, creating: true)
            try await recordAudit(on: tx, org: org, caller: caller, id: model.requireID(), action: "jfrog.created")
            return try JFrogSummary(model)
        }
    }

    func list(org: UUID, caller: UUID) async throws -> [JFrogSummary] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, ownerOnly: false)
            return try await JFrogIntegration.query(on: tx).filter(\.$organization.$id == org)
                .sort(\.$name).all().map(JFrogSummary.init)
        }
    }

    func get(org: UUID, caller: UUID, id: UUID, ownerOnly: Bool) async throws -> JFrogSummary {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, ownerOnly: ownerOnly)
            return try JFrogSummary(try await Self.find(tx, org: org, id: id))
        }
    }

    func update(org: UUID, caller: UUID, id: UUID, input: JFrogPatch) async throws -> JFrogSummary {
        try await database.transaction { tx in
            try await Self.authorizeOwnerWrite(tx, org: org, caller: caller)
            // 읽고 합쳐서 쓰는 수정이므로 행을 먼저 잠근다. 잠그지 않으면 서로 다른 필드를 고치는 두 요청이 같은
            // 옛 값을 읽고, 나중에 쓰는 쪽이 먼저 쓴 쪽의 변경을 옛 값으로 되돌린다.
            let model = try await Self.find(tx, org: org, id: id, lock: true)
            // 인증 참조를 바꾸지 않는 요청은 저장된 참조를 그대로 둔다(API 가 받지 않는 종류여도).
            let replacement = try input.merging(model).model(org: org, keeping: input.authReference == nil ? model.authReference : nil)
            model.name = replacement.name; model.baseURL = replacement.baseURL
            model.repositoryKey = replacement.repositoryKey; model.storeType = replacement.storeType
            model.authReferenceKind = replacement.authReferenceKind; model.authReferenceValue = replacement.authReferenceValue
            try await Self.save(model, on: tx, creating: false)
            try await recordAudit(on: tx, org: org, caller: caller, id: model.requireID(), action: "jfrog.updated")
            return try JFrogSummary(model)
        }
    }

    func delete(org: UUID, caller: UUID, id: UUID) async throws {
        try await database.transaction { tx in
            try await Self.authorizeOwnerWrite(tx, org: org, caller: caller)
            try await Self.find(tx, org: org, id: id).delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, id: id, action: "jfrog.deleted")
        }
    }

    private func recordAudit(on tx: any Database, org: UUID, caller: UUID, id: UUID, action: String) async throws {
        guard let organization = try await Organization.find(org, on: tx),
              let actor = try await User.find(caller, on: tx) else { throw JFrogStoreError.notFound }
        let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                                   actorID: caller, actorLabel: actor.email, action: action, subject: id.uuidString, outcome: .success)
        event.ip = clientIP
        try await event.create(on: tx)
    }

    /// owner 전용 **쓰기**의 인가. 멤버십을 읽기만 하면, 그 직후 다른 owner 가 caller 를 강등·제거해도 이 요청은
    /// 이미 통과한 판정으로 통합을 바꾼다. 조직 저장소와 같은 방식으로 owner 행을 잠가, 강등·제거가 이 트랜잭션이
    /// 끝난 뒤에야 진행되게 한다. owner 가 아니면(비-멤버·다른 조직 포함) notFound.
    private static func authorizeOwnerWrite(_ tx: any Database, org: UUID, caller: UUID) async throws {
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller) }
        catch OrgStoreError.notFound { throw JFrogStoreError.notFound }
    }

    private static func authorize(_ tx: any Database, org: UUID, caller: UUID, ownerOnly: Bool) async throws {
        let query = Membership.query(on: tx).filter(\.$organization.$id == org).filter(\.$user.$id == caller)
        if ownerOnly { query.filter(\.$role == .owner) }
        guard try await query.first() != nil else { throw JFrogStoreError.notFound }
    }

    private static func find(_ tx: any Database, org: UUID, id: UUID, lock: Bool = false) async throws -> JFrogIntegration {
        if lock, let sql = tx as? any SQLDatabase {
            try await sql.raw("""
                SELECT id FROM \(ident: JFrogIntegration.schema)
                WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR UPDATE
                """).run()
        }
        guard let model = try await JFrogIntegration.query(on: tx).filter(\.$id == id)
            .filter(\.$organization.$id == org).first() else { throw JFrogStoreError.notFound }
        return model
    }

    private static func save(_ model: JFrogIntegration, on tx: any Database, creating: Bool) async throws {
        do {
            if creating { try await model.create(on: tx) } else { try await model.update(on: tx) }
        } catch {
            if FluentTokenStore.isUniqueViolation(error) { throw JFrogStoreError.nameTaken }
            throw error
        }
    }
}
