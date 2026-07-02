import Fluent
import Foundation
import RegistryCore
import SQLKit

/// ``OrgManaging``의 운영 구현(요청 DB 바인딩). 멤버 변경 인가·마지막 owner 보호를 **트랜잭션 + 행 잠금**으로
/// 강제한다: caller의 멤버십 행을 `FOR UPDATE`로 잠가 owner인지 권위적으로 재확인하고, owner 집합을 잠가
/// 재집계해 마지막 owner 제거/강등을 직렬화·차단한다(동시 강등 경합 안전).
struct FluentOrgStore: OrgManaging {
    let database: any Database

    func createOrg(name: String, slug: String, ownerUserID: UUID, claimScope: Bool) async throws -> OrgSummary {
        let organization: Organization
        do { organization = try Organization(name: name, slug: slug) }
        catch { throw OrgStoreError.invalidSlug }
        // claimScope면 slug가 scope 문법(소문자·길이 ≤39)도 만족해야 한다(slug는 최대 63자라 항상 같지 않다).
        // Sendable한 String 값만 캡처하고(클로저 동시성), 트랜잭션 내부에서 Scope를 재구성한다.
        let scopeValueToClaim: String?
        if claimScope {
            do { scopeValueToClaim = try Scope(organization.slug).value }
            catch { throw OrgStoreError.invalidSlug }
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
            _ = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            // 미지 사용자는 명시적 사전 점검(FK 위반 23503은 isUniqueViolation(23505)이 잡지 못함).
            guard try await User.find(targetUserID, on: tx) != nil else { throw OrgStoreError.memberNotFound }
            let membership = Membership(userID: targetUserID, organizationID: org, role: role)
            do { try await membership.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw OrgStoreError.alreadyMember }
                throw error
            }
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
        }
    }

    func changeRole(org: UUID, caller: UUID, targetUserID: UUID, newRole: MembershipRole) async throws -> (member: MemberSummary, changed: Bool) {
        try await database.transaction { tx in
            let ownerCount = try await Self.authorizeOwnerLocked(tx, org: org, caller: caller)
            guard let target = try await Self.targetMembership(tx, org: org, userID: targetUserID) else {
                throw OrgStoreError.memberNotFound
            }
            // 마지막 owner를 owner가 아닌 역할로 강등하면 거부.
            if target.role == .owner && newRole != .owner && ownerCount <= 1 { throw OrgStoreError.lastOwner }
            if target.role == newRole {
                // 같은 역할 — 멱등 no-op(쓰기 없음). changed=false로 호출부가 감사를 건너뛰게 한다.
                return (MemberSummary(userID: targetUserID, organizationID: org, role: newRole, createdAt: target.createdAt), false)
            }
            target.role = newRole
            try await target.update(on: tx)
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

    // MARK: - 트랜잭션 헬퍼(행 잠금)

    /// 조직의 owner 행 전체를 **`user_id` 정렬 순서**로 `FOR UPDATE` 잠그고(동시 강등/제거를 직렬화하며 **데드락
    /// 회피** — 두 트랜잭션이 같은 순서로 같은 집합을 잠금), caller가 그 집합에 속하는지로 owner 인가를 한다.
    /// caller가 owner 집합에 없으면(비-owner/비-멤버/cross-tenant) notFound(역할/존재 oracle 없음). 반환은 owner 수.
    ///
    /// caller 자기 행만 먼저 잠근 뒤 owner 집합을 잠그면 서로 상대 행을 보유한 두 owner가 교착하므로, owner 집합을
    /// 일관 순서로 한 번에 잠그고 caller 멤버십을 그 잠긴 집합에서 도출한다(별도 caller-행 잠금 없음).
    func listAuditEvents(org: UUID, caller: UUID, action: String?, page: Int, perPage: Int) async throws -> [AuditSummary] {
        // owner 전용 권위적 확인(non-owner/비-멤버/cross-tenant/미지 org → notFound; 역할/존재 oracle 없음).
        // 읽기이므로 FOR UPDATE 불필요 — 쓰기 경로의 마지막-owner 직렬화와 달리 stale 읽기는 무해하다.
        guard try await Membership.query(on: database)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller)
            .filter(\.$role == .owner)
            .first() != nil
        else { throw OrgStoreError.notFound }

        // page/perPage는 컨트롤러에서 정규화되나 스토어에서도 방어적으로 클램프한다(직접 호출·잘못된 값 대비).
        let safePage = max(page, 1)
        let safePerPage = min(max(perPage, 1), 100)
        let offset = (safePage - 1) * safePerPage

        var query = AuditEvent.query(on: database).filter(\.$organization.$id == org)
        if let action, !action.isEmpty { query = query.filter(\.$action == action) }
        let events = try await query
            .sort(\.$createdAt, .descending)
            .sort(\.$id, .descending)   // createdAt 동률에도 결정적 총순서 — 페이지 경계에서 중복/누락 방지.
            .range(offset ..< (offset + safePerPage))
            .all()
        return try events.map { event in
            AuditSummary(id: try event.requireID(), action: event.action, subject: event.subject,
                         actorLabel: event.actorLabel, detail: event.detail, ip: event.ip, createdAt: event.createdAt)
        }
    }

    private static func authorizeOwnerLocked(_ tx: any Database, org: UUID, caller: UUID) async throws -> Int {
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

    private static func targetMembership(_ tx: any Database, org: UUID, userID: UUID) async throws -> Membership? {
        try await Membership.query(on: tx)
            .filter(\.$organization.$id == org)
            .filter(\.$user.$id == userID)
            .first()
    }
}
