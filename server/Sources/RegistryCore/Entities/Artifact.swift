import FluentKit
import Foundation

/// 릴리스가 생성하는 불변 아티팩트(소스 아카이브·매니페스트·메타데이터).
/// 콘텐츠는 객체 스토리지(S3/MinIO)에 두고, 여기에는 무결성 정보와 스토리지 키만 보관한다.
public final class Artifact: Model, @unchecked Sendable {
    public static let schema = "artifacts"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "release_id")
    public var release: Release

    /// 아티팩트 종류. String raw value로 저장.
    @Field(key: "kind")
    public var kind: ArtifactKind

    /// 콘텐츠 SHA-256 체크섬(소문자 hex).
    @Field(key: "checksum")
    public var checksum: String

    /// 바이트 크기.
    @Field(key: "byte_size")
    public var byteSize: Int

    /// 객체 스토리지 키(버킷 내 경로).
    @Field(key: "storage_key")
    public var storageKey: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    public init(
        id: UUID? = nil,
        releaseID: Release.IDValue,
        kind: ArtifactKind,
        checksum: String,
        byteSize: Int,
        storageKey: String
    ) {
        self.id = id
        self.$release.id = releaseID
        self.kind = kind
        self.checksum = checksum
        self.byteSize = byteSize
        self.storageKey = storageKey
    }
}

/// `artifacts` 테이블 생성. (release, kind) 복합 유일(릴리스당 종류별 1개).
public struct CreateArtifact: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Artifact.schema)
            .id()
            .field("release_id", .uuid, .required, .references(Release.schema, "id", onDelete: .cascade))
            .field("kind", .string, .required)
            .field("checksum", .string, .required)
            .field("byte_size", .int, .required)
            .field("storage_key", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "release_id", "kind")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Artifact.schema).delete()
    }
}
