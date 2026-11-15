import Fluent
import Foundation
import RegistryCore
import SQLKit

/// ``OrgManaging``의 운영 구현(요청 DB 바인딩). 멤버 변경 인가·마지막 owner 보호를 **트랜잭션 + 행 잠금**으로
/// 강제한다: caller의 멤버십 행을 `FOR UPDATE`로 잠가 owner인지 권위적으로 재확인하고, owner 집합을 잠가
/// 재집계해 마지막 owner 제거/강등을 직렬화·차단한다(동시 강등 경합 안전).
struct FluentOrgStore: OrgManaging {
    let database: any Database
    let clientIP: String?

    init(database: any Database, clientIP: String? = nil) {
        self.database = database
        self.clientIP = clientIP
    }

    func createOrg(name: String, slug: String, ownerUserID: UUID, claimScope: Bool) async throws -> OrgSummary {
        let organization: Organization
        do { organization = try Organization(name: name, slug: slug) }
        catch { throw OrgStoreError.invalidSlug }
        // claimScope면 slug가 scope 문법(소문자·길이 ≤39)도 만족해야 한다(slug는 최대 63자라 항상 같지 않다).
        // Sendable한 String 값만 캡처하고(클로저 동시성), 트랜잭션 내부에서 Scope를 재구성한다.
        let scopeValueToClaim: String?
        if claimScope {
            let scope: Scope
            do { scope = try Scope(organization.slug) }
            catch { throw OrgStoreError.invalidSlug }
            // 🔴 구문은 유효하지만 **이 서버의 루트 라우트와 겹치는** 이름은 여기서 막는다(#322).
            // `invalidSlug` 로 뭉개면 "slug 형식이 올바르지 않다"고만 안내되어, 사용자는 형식을
            // 아무리 고쳐도 통과하지 못하면서 이유를 알 수 없다 — 전용 오류로 구분한다.
            guard !ReservedScope.isReserved(scope) else { throw OrgStoreError.reservedScope }
            scopeValueToClaim = scope.value
        } else {
            scopeValueToClaim = nil
        }

        return try await database.transaction { tx in
            do { try await organization.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw OrgStoreError.slugTaken }
                throw error
            }
            let orgID = try organization.requireID()
            try await Membership(userID: ownerUserID, organizationID: orgID, role: .owner).create(on: tx)

            var claimedScope: String?
            if let scopeValueToClaim {
                let packageScope = PackageScope(organizationID: orgID, scope: try Scope(scopeValueToClaim))
                do { try await packageScope.create(on: tx) }
                catch {
                    if FluentTokenStore.isUniqueViolation(error) { throw OrgStoreError.scopeTaken }
                    throw error
                }
                claimedScope = scopeValueToClaim
            }
            try await recordAudit(on: tx, org: orgID, caller: ownerUserID, subject: organization.slug, action: "org.created")
            return OrgSummary(id: orgID, name: organization.name, slug: organization.slug,
                              role: .owner, claimedScope: claimedScope, createdAt: organization.createdAt)
        }
    }

    func listOrgsForUser(_ userID: UUID) async throws -> [OrgMembershipSummary] {
        let memberships = try await Membership.query(on: database)
            .filter(\.$user.$id == userID)
            .with(\.$organization)
            .all()
        return try memberships.map { membership in
            OrgMembershipSummary(
                id: try membership.organization.requireID(),
                name: membership.organization.name,
                slug: membership.organization.slug,
                role: membership.role)
        }
    }

    func addMember(org: UUID, caller: UUID, targetUserID: UUID, role: MembershipRole) async throws -> MemberSummary {
        try await database.transaction { tx in
            let snapshot = role == .owner ? try await SSOEmergencyPolicy.lockAccounts(org, caller: caller, adding: targetUserID, on: tx) : nil
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            // 미지 사용자는 명시적 사전 점검(FK 위반 23503은 isUniqueViolation(23505)이 잡지 못함).
            guard try await User.find(targetUserID, on: tx) != nil else { throw OrgStoreError.memberNotFound }
            if let snapshot, try await OrganizationSSO.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$enabled == true).filter(\.$enforced == true).first() != nil {
                try await SSOEmergencyPolicy.requirePrepared(org, snapshot: snapshot, adding: targetUserID, on: tx, path: "/api/orgs/\(org)/members")
            }
            let membership = Membership(userID: targetUserID, organizationID: org, role: role)
            do { try await membership.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw OrgStoreError.alreadyMember }
                throw error
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: targetUserID.uuidString,
                                            action: "org.member.added", detail: "role=\(role.rawValue)")
            return MemberSummary(userID: targetUserID, organizationID: org, role: role, createdAt: membership.createdAt)
        }
    }

    func removeMember(org: UUID, caller: UUID, targetUserID: UUID) async throws {
        try await database.transaction { tx in
            let ownerCount = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let target = try await Self.targetMembership(tx, org: org, userID: targetUserID) else {
                throw OrgStoreError.memberNotFound
            }
            if target.role == .owner && ownerCount <= 1 { throw OrgStoreError.lastOwner }
            try await target.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: targetUserID.uuidString,
                                            action: "org.member.removed")
        }
    }

    func changeRole(org: UUID, caller: UUID, targetUserID: UUID, newRole: MembershipRole) async throws -> (member: MemberSummary, changed: Bool) {
        try await database.transaction { tx in
            let snapshot = newRole == .owner ? try await SSOEmergencyPolicy.lockAccounts(org, caller: caller, adding: targetUserID, on: tx) : nil
            let ownerCount = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let target = try await Self.targetMembership(tx, org: org, userID: targetUserID) else {
                throw OrgStoreError.memberNotFound
            }
            // 마지막 owner를 owner가 아닌 역할로 강등하면 거부.
            if target.role == .owner && newRole != .owner && ownerCount <= 1 { throw OrgStoreError.lastOwner }
            if target.role == newRole {
                // 같은 역할 — 멱등 no-op이며 감사 이벤트도 추가하지 않는다.
                return (MemberSummary(userID: targetUserID, organizationID: org, role: newRole, createdAt: target.createdAt), false)
            }
            if let snapshot, try await OrganizationSSO.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$enabled == true).filter(\.$enforced == true).first() != nil {
                try await SSOEmergencyPolicy.requirePrepared(org, snapshot: snapshot, adding: targetUserID, on: tx, path: "/api/orgs/\(org)/members")
            }
            target.role = newRole
            try await target.update(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: targetUserID.uuidString,
                                            action: "org.member.role_changed", detail: "role=\(newRole.rawValue)")
            return (MemberSummary(userID: targetUserID, organizationID: org, role: newRole, createdAt: target.createdAt), true)
        }
    }

    func listScopes(org: UUID, caller: UUID) async throws -> [ScopeSummary] {
        // caller가 org의 멤버일 때만 노출(아니면 notFound — cross-tenant 격리, 역할 무관).
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .first() != nil
        else { throw OrgStoreError.notFound }

        let scopes = try await PackageScope.query(on: database)
            .filter(\.$organization.$id == org)
            .sort(\.$name)
            .all()
        return scopes.map { ScopeSummary(name: $0.name, createdAt: $0.createdAt) }
    }

    func listPackages(org: UUID, caller: UUID) async throws -> [PackageSummary] {
        // listScopes와 동일한 멤버십 확인(cross-tenant/비-멤버 → notFound, oracle 없음).
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .first() != nil
        else { throw OrgStoreError.notFound }

        struct PackageRow: Decodable {
            let id: UUID
            let scope: String
            let name: String
            let visibility: PackageVisibility
            let created_at: Date?
        }
        let sql = try PublishJobs.sql(database)
        let access = PackageAuthorization.predicate(.user(userID: caller, organizationID: org), required: .packageRead)
        // Filter before loading releases/signatures so unauthorized package metadata never enters the response.
        let packages = try await sql.raw("""
            SELECT p.id, s.name AS scope, p.name, p.visibility, p.created_at
            FROM packages p JOIN scopes s ON s.id = p.scope_id
            WHERE s.organization_id = \(bind: org)
              AND EXISTS (SELECT 1 FROM memberships m WHERE m.organization_id = \(bind: org) AND m.user_id = \(bind: caller))
              AND (p.visibility = 'public' OR \(access))
            ORDER BY p.name, p.id
            """).all(decoding: PackageRow.self)
        guard !packages.isEmpty else { return [] }
        let releases = try await Release.query(on: database).filter(\.$package.$id ~~ packages.map(\.id)).all()
        let signatures = try await ReleaseSignatureRecord.query(on: database).filter(\.$release.$id ~~ releases.compactMap(\.id)).all()
        let signedIDs = Set(signatures.map { $0.$release.id })
        return packages.map { package in
            let versions = releases.filter { $0.$package.id == package.id }.sorted {
                guard let lhs = try? SemanticVersion($0.version), let rhs = try? SemanticVersion($1.version) else { return $0.version > $1.version }
                return lhs > rhs
            }
            var summary = PackageSummary(id: package.id, scope: package.scope, name: package.name,
                           visibility: package.visibility, createdAt: package.created_at)
            summary.versionCount = versions.count
            summary.latestVersion = versions.first?.version
            summary.signed = versions.first?.id.map(signedIDs.contains) ?? false
            return summary
        }
    }

    func listAuditEvents(org: UUID, caller: UUID, action: String?, page: Int, perPage: Int) async throws -> [AuditSummary] {
        // owner 전용 권위적 확인(non-owner/비-멤버/cross-tenant/미지 org → notFound; 역할/존재 oracle 없음).
        // 읽기이므로 FOR UPDATE 불필요 — 쓰기 경로의 마지막-owner 직렬화와 달리 stale 읽기는 무해하다.
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .filter(\.$role == .owner)
            .first() != nil
        else { throw OrgStoreError.notFound }

        let (offset, limit) = Self.auditPageBounds(page: page, perPage: perPage)
        var query = AuditEvent.query(on: database).filter(\.$organization.$id == org)
        if let action, !action.isEmpty { query = query.filter(\.$action == action) }
        let events = try await query
            .sort(\.$createdAt, .descending)
            .sort(\.$id, .descending)   // createdAt 동률에도 결정적 총순서 — 페이지 경계에서 중복/누락 방지.
            .range(offset ..< (offset + limit))
            .all()
        return try events.map { event in
            AuditSummary(id: try event.requireID(), action: event.action, subject: event.subject,
                         actorLabel: event.actorLabel, detail: event.detail, ip: event.ip, createdAt: event.createdAt,
                         outcome: event.outcome)
        }
    }

    func createTokenAsOwner(org: UUID, caller: UUID, name: String, tokenHash: String,
                            scopes: [TokenScope], expiresAt: Date?, packages: [TokenPackageCapability]) async throws -> TokenSummary {
        try await database.transaction { tx in
            try await PublishJobs.lock(tx)
            let sql = try PublishJobs.sql(tx)
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil else {
                throw OrgStoreError.notFound
            }
            // authorizeOwnerLocked가 owner 집합을 FOR UPDATE로 잠그고 caller가 그 안에 있는지 확인한다 —
            // 이 잠금이 유지되는 동안 삽입까지 마쳐야 "확인 후 강등"(TOCTOU) 경합을 차단한다(Codex #281 P1).
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            let token = try Token(organizationID: org, name: name, tokenHash: tokenHash,
                                  scopes: scopes, expiresAt: expiresAt)
            do {
                try await token.create(on: tx)
            } catch {
                if FluentTokenStore.isUniqueViolation(error) { throw TokenStoreError.hashCollision }
                throw error
            }
            try await TokenPackagePolicy.store(packages, for: token, on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: token.requireID().uuidString,
                                  action: "token.issued", detail: "scopes=\(token.scopes.map(\.rawValue).joined(separator: ",")),via=session")
            return TokenSummary(id: try token.requireID(), name: token.name, scopes: token.scopes,
                                lastUsedAt: nil, lastUsedIP: nil, expiresAt: token.expiresAt,
                                revokedAt: nil, createdAt: token.createdAt, packages: packages)
        }
    }

    func listTokensAsOwner(org: UUID, caller: UUID) async throws -> [TokenSummary] {
        // listAuditEvents와 동일한 owner 전용 확인(읽기이므로 FOR UPDATE 불필요).
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .filter(\.$role == .owner)
            .first() != nil
        else { throw OrgStoreError.notFound }

        let tokens = try await Token.query(on: database)
            .filter(\.$organization.$id == org)
            .sort(\.$createdAt, .descending)
            .all()
        let caps = try await TokenPackagePolicy.list(tokenIDs: tokens.map { try $0.requireID() }, org: org, on: database)
        return try tokens.map { token in
            let id = try token.requireID()
            return TokenSummary(id: id, name: token.name, scopes: token.scopes,
                        lastUsedAt: token.lastUsedAt, lastUsedIP: token.lastUsedIP,
                        expiresAt: token.expiresAt, revokedAt: token.revokedAt, createdAt: token.createdAt,
                        packages: caps[id] ?? [])
        }
    }

    func listMembersAsOwner(org: UUID, caller: UUID) async throws -> [MemberListing] {
        // listTokensAsOwner와 동일한 owner 전용 확인(읽기이므로 FOR UPDATE 불필요).
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .filter(\.$role == .owner)
            .first() != nil
        else { throw OrgStoreError.notFound }

        // .with(\.$user)로 eager load — user 프로퍼티는 join만으로는 안 채워진다.
        let memberships = try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .with(\.$user)
            .sort(\.$createdAt)
            .all()
        return memberships.map { m in
            MemberListing(userID: m.$user.id, email: m.user.email, name: m.user.name, role: m.role, createdAt: m.createdAt)
        }
    }

    func revokeTokenAsOwner(org: UUID, caller: UUID, tokenID: UUID) async throws {
        try await database.transaction { tx in
            try await PublishJobs.lock(tx)
            // createTokenAsOwner와 동일하게 owner 집합을 FOR UPDATE로 잠근 채 폐기까지 마친다(TOCTOU 차단).
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let token = try await FluentTokenStore.lockedToken(id: tokenID, organizationID: org, on: tx)
            else { throw TokenStoreError.notFound }
            try await PublishJobs.cancelQueued(tokenID: tokenID, organizationID: org, on: tx)
            // 멱등: 이미 폐기됐으면 그대로 성공(timestamp 보존) — FluentTokenStore.revoke와 동일 계약.
            guard token.revokedAt == nil else { return }
            token.revokedAt = Date()
            try await token.update(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: tokenID.uuidString,
                                  action: "token.revoked", detail: "via=session")
        }
    }

    /// page/perPage를 안전 범위로 정규화하고 (offset, limit)을 계산한다. **page 상한(100만)으로 offset 오버플로우
    /// (Swift 정수 오버플로우는 런타임 트랩→프로세스 중단, Codex #215 P1)를 막는다** — 100만 페이지 × ≤100 = 1e8로
    /// 유한하며, 실 감사 테이블은 이 깊이에 도달하지 않는다(그 전에 action 필터/기간으로 좁힌다). 순수 함수(DB 불필요)
    /// 라 단위 테스트로 회귀를 고정한다. ponytail: page 상한 100만, 그 이상 필요하면 keyset 페이지네이션으로.
    static func auditPageBounds(page: Int, perPage: Int) -> (offset: Int, limit: Int) {
        let safePerPage = min(max(perPage, 1), 100)
        let safePage = min(max(page, 1), 1_000_000)
        return ((safePage - 1) * safePerPage, safePerPage)
    }

    // MARK: - 트랜잭션 헬퍼(행 잠금)

    /// 조직의 owner 행 전체를 **`user_id` 정렬 순서**로 `FOR UPDATE` 잠그고(동시 강등/제거를 직렬화하며 **데드락
    /// 회피** — 두 트랜잭션이 같은 순서로 같은 집합을 잠금), caller가 그 집합에 속하는지로 owner 인가를 한다.
    /// caller가 owner 집합에 없으면(비-owner/비-멤버/cross-tenant) notFound(역할/존재 oracle 없음). 반환은 owner 수.
    ///
    /// caller 자기 행만 먼저 잠근 뒤 owner 집합을 잠그면 서로 상대 행을 보유한 두 owner가 교착하므로, owner 집합을
    /// 일관 순서로 한 번에 잠그고 caller 멤버십을 그 잠긴 집합에서 도출한다(별도 caller-행 잠금 없음).
    /// 조직에 속한 다른 리소스의 owner 전용 쓰기(예: JFrog 통합)도 같은 잠금으로 인가한다.
    static func authorizeOwnerLocked(_ tx: any Database, org: UUID, caller: UUID) async throws -> Int {
        let sql = tx as! any SQLDatabase
        struct OwnerRow: Decodable { let user_id: UUID }
        let rows = try await sql.raw("""
            SELECT user_id FROM memberships
            WHERE organization_id = \(bind: org) AND role = \(bind: MembershipRole.owner.rawValue)
            ORDER BY user_id
            FOR UPDATE
            """).all(decoding: OwnerRow.self)
        let owners = Set(rows.map(\.user_id))
        guard owners.contains(caller) else { throw OrgStoreError.notFound }
        return owners.count
    }

    func recordAudit(on tx: any Database, org: UUID, caller: UUID, subject: String,
                                       action: String, detail: String? = nil) async throws {
        guard let organization = try await Organization.find(org, on: tx),
              let actor = try await User.find(caller, on: tx) else { throw OrgStoreError.notFound }
        let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                                   actorID: caller, actorLabel: actor.email,
                                   action: action, subject: subject, detail: detail, outcome: .success)
        event.ip = clientIP
        // Failure must escape the permission transaction; best-effort recording would lose the event.
        try await event.create(on: tx)
    }

    private static func targetMembership(_ tx: any Database, org: UUID, userID: UUID) async throws -> Membership? {
        try await Membership.query(on: tx)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == userID)
            .first()
    }
}
