import Fluent
import RegistryCore
import Foundation

struct FluentJFrogStore: JFrogManaging {
    let database: any Database

    func create(org: UUID, caller: UUID, input: JFrogInput) async throws -> JFrogSummary {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, ownerOnly: true)
            let model = try input.model(org: org)
            try await Self.save(model, on: tx, creating: true)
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
            try await Self.authorize(tx, org: org, caller: caller, ownerOnly: true)
            let model = try await Self.find(tx, org: org, id: id)
            // 인증 참조를 바꾸지 않는 요청은 저장된 참조를 그대로 둔다(API 가 받지 않는 종류여도).
            let replacement = try input.merging(model).model(org: org, keeping: input.authReference == nil ? model.authReference : nil)
            model.name = replacement.name; model.baseURL = replacement.baseURL
            model.repositoryKey = replacement.repositoryKey; model.storeType = replacement.storeType
            model.authReferenceKind = replacement.authReferenceKind; model.authReferenceValue = replacement.authReferenceValue
            try await Self.save(model, on: tx, creating: false)
            return try JFrogSummary(model)
        }
    }

    func delete(org: UUID, caller: UUID, id: UUID) async throws {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, ownerOnly: true)
            try await Self.find(tx, org: org, id: id).delete(on: tx)
        }
    }

    private static func authorize(_ tx: any Database, org: UUID, caller: UUID, ownerOnly: Bool) async throws {
        let query = Membership.query(on: tx).filter(\.$organization.$id == org).filter(\.$user.$id == caller)
        if ownerOnly { query.filter(\.$role == .owner) }
        guard try await query.first() != nil else { throw JFrogStoreError.notFound }
    }

    private static func find(_ tx: any Database, org: UUID, id: UUID) async throws -> JFrogIntegration {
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
