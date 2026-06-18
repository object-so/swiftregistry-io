import FluentKit
import Foundation
import SQLKit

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

    /// 아티팩트를 생성한다. checksum은 소문자 SHA-256 hex, byteSize는 음수가 아니어야 한다
    /// (불변 아티팩트의 무결성 메타데이터 보장).
    /// - Throws: 형식 위반 시 ``ArtifactError``.
    public init(
        id: UUID? = nil,
        releaseID: Release.IDValue,
        kind: ArtifactKind,
        checksum: String,
        byteSize: Int,
        storageKey: String
    ) throws {
        guard Integrity.isSHA256Hex(checksum) else { throw ArtifactError.invalidChecksum }
        guard byteSize >= 0 else { throw ArtifactError.negativeByteSize }
        guard !storageKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ArtifactError.emptyStorageKey
        }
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
            .field("byte_size", .int64, .required)
            .field("storage_key", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "release_id", "kind")
            .create()

        // 무결성 메타데이터를 DB가 강제한다: checksum은 소문자 SHA-256 hex, byte_size는 음수 불가.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE artifacts
                ADD CONSTRAINT artifact_checksum_sha256
                CHECK (checksum ~ '^[0-9a-f]{64}$')
                """).run()
            try await sql.raw("""
                ALTER TABLE artifacts
                ADD CONSTRAINT artifact_byte_size_nonneg
                CHECK (byte_size >= 0)
                """).run()
            // kind는 String 컬럼이므로 알려진 값만 허용한다.
            try await sql.raw("""
                ALTER TABLE artifacts
                ADD CONSTRAINT artifact_kind_known
                CHECK (kind IN ('source_archive', 'manifest', 'metadata'))
                """).run()
            // storage_key는 객체 스토리지 위치이므로 비어 있을 수 없다.
            try await sql.raw("""
                ALTER TABLE artifacts
                ADD CONSTRAINT artifact_storage_key_present
                CHECK (length(btrim(storage_key, E' \\t\\n\\r\\f\\x0B')) > 0)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Artifact.schema).delete()
    }
}

/// ``Artifact`` 구성 실패 사유.
public enum ArtifactError: Error, Equatable, Sendable, CustomStringConvertible {
    /// checksum이 소문자 SHA-256 hex(64자)가 아님.
    case invalidChecksum
    /// byteSize가 음수.
    case negativeByteSize
    /// storageKey가 비어 있음(객체 스토리지 위치 없음).
    case emptyStorageKey

    public var description: String {
        switch self {
        case .invalidChecksum:
            return "아티팩트 checksum은 소문자 SHA-256 hex(64자)여야 합니다."
        case .negativeByteSize:
            return "아티팩트 byteSize는 음수일 수 없습니다."
        case .emptyStorageKey:
            return "아티팩트 storageKey는 비어 있을 수 없습니다."
        }
    }
}
