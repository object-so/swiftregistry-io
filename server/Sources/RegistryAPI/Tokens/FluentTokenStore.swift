import Fluent
import Foundation
import RegistryCore

/// ``TokenManaging``의 운영 구현. 요청 DB에 바인딩되며 모든 질의를 **발급자 조직으로 스코프**한다(교차 테넌트
/// 격리). 평문은 절대 받지 않고(해시만), 폐기는 멱등이다.
struct FluentTokenStore: TokenManaging {
    let database: any Database

    func create(_ record: NewTokenRecord) async throws -> TokenSummary {
        let token = try Token(
            organizationID: record.organizationID,
            name: record.name,
            tokenHash: record.tokenHash,
            scopes: record.scopes,
            expiresAt: record.expiresAt
        )
        do {
            try await token.create(on: database)
        } catch {
            // token_hash UNIQUE 위반(해시 충돌은 사실상 불가능) → 누설 없는 일반 충돌로 매핑.
            if Self.isUniqueViolation(error) { throw TokenStoreError.hashCollision }
            throw error
        }
        return try Self.summary(token)
    }

    func list(organizationID: UUID) async throws -> [TokenSummary] {
        let tokens = try await Token.query(on: database)
            .filter(\.$organization.$id == organizationID)
            .sort(\.$createdAt, .descending)
            .all()
        return try tokens.map(Self.summary)
    }

    func revoke(id: UUID, organizationID: UUID) async throws {
        // 조직 스코프 조회 — 타 조직 id는 0행 → notFound(존재 oracle 없음).
        guard let token = try await Token.query(on: database)
            .filter(\.$id == id)
            .filter(\.$organization.$id == organizationID)
            .first()
        else {
            throw TokenStoreError.notFound
        }
        // 멱등: 이미 폐기됐으면 그대로 성공(timestamp 보존).
        guard token.revokedAt == nil else { return }
        token.revokedAt = Date()
        try await token.update(on: database)
    }

    private static func summary(_ token: Token) throws -> TokenSummary {
        TokenSummary(
            id: try token.requireID(),
            name: token.name,
            scopes: token.scopes,
            lastUsedAt: token.lastUsedAt,
            lastUsedIP: token.lastUsedIP,
            expiresAt: token.expiresAt,
            revokedAt: token.revokedAt,
            createdAt: token.createdAt
        )
    }

    /// Postgres UNIQUE 위반(23505) 탐지. 드라이버 오류 표현이 버전마다 달라 문자열로 보수적으로 매칭한다
    /// (``FluentPublishStore``와 동일 — 향후 공용 헬퍼로 호이스트 대상).
    static func isUniqueViolation(_ error: any Error) -> Bool {
        let text = String(reflecting: error).lowercased()
        return text.contains("23505") || text.contains("duplicate key") || text.contains("unique constraint")
    }
}
