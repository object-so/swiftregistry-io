import Fluent
import Foundation
import RegistryCore
import SQLKit

/// ``MirrorManaging``의 운영 구현(요청 DB 바인딩, #74). 인가는 트랜잭션 내 권위적 멤버십 읽기로 강제한다 —
/// 쓰기는 owner, 읽기는 멤버. cross-tenant/비인가는 404(``MirrorStoreError/notFound``). upstream URL 검증은
/// ``MirrorProfile`` init(자격증명·부적합 스킴·query/fragment 거부)을 재사용한다(중복 구현 금지).
struct FluentMirrorStore: MirrorManaging {
    let database: any Database
    var clientIP: String? = nil
    var organizationTokenID: UUID? = nil

    func createMirror(org: UUID, caller: UUID, name: String, kind: MirrorKind, upstreamURL: String) async throws -> MirrorSummary {
        try await database.transaction { tx in
            try await requireOwner(tx, org: org, caller: caller)
            let profile: MirrorProfile
            do { profile = try MirrorProfile(organizationID: org, name: name, kind: kind, upstreamURL: upstreamURL) }
            catch { throw MirrorStoreError.invalidUpstream }
            do { try await profile.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw MirrorStoreError.nameTaken }
                throw error
            }
            try await recordAudit(on: tx, org: org, caller: caller, action: "mirror.created", subject: profile.name, detail: "kind=\(profile.kind.rawValue)")
            return try Self.summary(profile)
        }
    }

    func listMirrors(org: UUID, caller: UUID) async throws -> [MirrorSummary] {
        // caller가 org의 멤버일 때만 노출(역할 무관 — cross-tenant 격리, notFound).
        try await requireRead(database, org: org, caller: caller)

        let profiles = try await MirrorProfile.query(on: database)
            .filter(\.$organization.$id == org)
            .sort(\.$name)
            .all()
        return try profiles.map(Self.summary)
    }

    func updateMirror(org: UUID, caller: UUID, mirrorID: UUID, upstreamURL: String) async throws -> MirrorSummary {
        try await database.transaction { tx in
            try await requireOwner(tx, org: org, caller: caller)
            guard let profile = try await Self.find(tx, org: org, mirrorID: mirrorID) else { throw MirrorStoreError.notFound }
            // upstream URL 검증(init과 동일 규칙 재사용): 실패면 invalidUpstream(저장 안 함).
            do { _ = try MirrorProfile(organizationID: org, name: profile.name, kind: profile.kind, upstreamURL: upstreamURL) }
            catch { throw MirrorStoreError.invalidUpstream }
            profile.upstreamURL = upstreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
            try await profile.update(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, action: "mirror.updated", subject: profile.name)
            return try Self.summary(profile)
        }
    }

    func deleteMirror(org: UUID, caller: UUID, mirrorID: UUID) async throws {
        try await database.transaction { tx in
            try await requireOwner(tx, org: org, caller: caller)
            guard let profile = try await Self.find(tx, org: org, mirrorID: mirrorID) else { throw MirrorStoreError.notFound }
            try await profile.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, action: "mirror.deleted", subject: mirrorID.uuidString)
        }
    }

    func registryMirrorMap(org: UUID, caller: UUID, for dependencies: [RepositoryURL]) async throws -> MirrorMap {
        // 멤버 확인(엔드포인트 auth·cross-tenant 격리 — 아니면 notFound, oracle 없음).
        try await requireRead(database, org: org, caller: caller)

        guard !dependencies.isEmpty else { return MirrorMap() }
        // 레지스트리 전역 매핑(canonical_url 유일)을 배치 조회하고 Package(scope·name)를 join한다.
        let canonicals = dependencies.map(\.canonical)
        let mappings = try await RepositoryMapping.query(on: database)
            .filter(\.$canonicalURL ~~ canonicals)
            .all()
        guard !mappings.isEmpty else { return MirrorMap() }
        let packages = try await Package.query(on: database)
            .filter(\.$id ~~ mappings.map { $0.$package.id })
            .with(\.$scope)
            .all()
        // **anti-enumeration(#50 규약)**: 요청자가 볼 수 있는 패키지만 해소한다 — public 또는 **요청 org 소유** private.
        // 그렇지 않으면 타 org의 private 패키지 식별자가 진단 리포트로 cross-tenant 누출된다(Codex #219 P1).
        let visible = packages.filter { $0.visibility == .public || $0.scope.$organization.id == org }
        let packageByID = Dictionary(visible.compactMap { pkg in (try? pkg.requireID()).map { ($0, pkg) } },
                                     uniquingKeysWith: { first, _ in first })
        let rules: [MirrorMapping] = mappings.compactMap { mapping in
            guard let pkg = packageByID[mapping.$package.id],
                  let url = try? RepositoryURL(mapping.canonicalURL),
                  let scope = try? Scope(pkg.scope.name),
                  let name = try? PackageName(pkg.name) else { return nil }
            return MirrorMapping(repositoryURL: url, scope: scope, name: name)
        }
        return MirrorMap(rules)
    }

    private func recordAudit(on tx: any Database, org: UUID, caller: UUID, action: String, subject: String, detail: String? = nil) async throws {
        guard let organization = try await Organization.find(org, on: tx) else { throw MirrorStoreError.notFound }
        if let tokenID = organizationTokenID {
            let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                actorLabel: "organization-token:" + tokenID.uuidString, action: action, subject: subject, detail: detail, outcome: .success)
            event.ip = clientIP
            try await event.create(on: tx)
            return
        }
        guard let actor = try await User.find(caller, on: tx) else { throw MirrorStoreError.notFound }
        let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                                   actorID: caller, actorLabel: actor.email, action: action, subject: subject, detail: detail, outcome: .success)
        event.ip = clientIP
        try await event.create(on: tx)
    }

    // MARK: - helpers

    /// caller가 org의 owner인지 권위적으로 확인(아니면 notFound — 비-owner/비-멤버/cross-tenant oracle 없음).
    private func requireOwner(_ tx: any Database, org: UUID, caller: UUID) async throws {
        if let id = organizationTokenID {
            // Read the link before locking users → membership → token, then verify it under the token lock.
            guard let token = try await Token.find(id, on: tx), token.$organization.id == org else { throw MirrorStoreError.notFound }
            let user = token.$user.id
            if let user {
                do { try await FluentTokenStore.authorizeLinkedOwner(user: user, org: org, on: tx) }
                catch TokenStoreError.notFound { throw MirrorStoreError.notFound }
            }
            let locked = try await requireToken(tx, org: org)
            guard locked.$user.id == user else { throw MirrorStoreError.notFound }
            return
        }
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller) }
        catch OrgStoreError.notFound { throw MirrorStoreError.notFound }
    }

    private func requireRead(_ db: any Database, org: UUID, caller: UUID) async throws {
        if organizationTokenID != nil { try await requireToken(db, org: org); return }
        guard try await Membership.query(on: db).filter(\.$organization.$id == org).filter(\.$user.$id == caller).first() != nil else {
            throw MirrorStoreError.notFound
        }
    }

    @discardableResult
    private func requireToken(_ db: any Database, org: UUID) async throws -> Token {
        guard let id = organizationTokenID, let sql = db as? any SQLDatabase else { throw MirrorStoreError.notFound }
        // Lock through the mutation so revocation/expiry cannot race the authoritative check.
        try await sql.raw("SELECT id FROM tokens WHERE id = \(bind: id) FOR SHARE").run()
        guard let token = try await Token.find(id, on: db), token.$organization.id == org, token.revokedAt == nil,
              token.expiresAt.map({ $0 > Date() }) ?? true, Permission.tokenGrants(token.scopes, .mirrorAdmin) else {
            throw MirrorStoreError.notFound
        }
        return token
    }

    /// org 스코프 내에서 미러를 찾는다(cross-tenant 조회 방지 — 다른 org의 mirrorID는 notFound).
    private static func find(_ tx: any Database, org: UUID, mirrorID: UUID) async throws -> MirrorProfile? {
        try await MirrorProfile.query(on: tx)
            .filter(\.$id == mirrorID)
            .filter(\.$organization.$id == org)
            .first()
    }

    private static func summary(_ p: MirrorProfile) throws -> MirrorSummary {
        MirrorSummary(id: try p.requireID(), organizationID: p.$organization.id,
                      name: p.name, kind: p.kind, upstreamURL: p.upstreamURL, createdAt: p.createdAt)
    }
}
