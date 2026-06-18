import Fluent

/// Phase 0 초기 마이그레이션. 마이그레이션 파이프라인이 실제로 스키마를 적용하는지 검증하기 위한
/// 최소 테이블. 도메인 스키마(org/user/scope/package/release/...)는 Phase 1에서 추가한다.
struct CreateBootstrap: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema("schema_bootstrap")
            .id()
            .field("applied_at", .datetime, .required)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema("schema_bootstrap").delete()
    }
}
