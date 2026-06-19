import FluentKit
import Foundation
import SQLKit

/// 한 릴리스의 매니페스트 원문(Package.swift / Package@swift-X.swift)을 인라인 TEXT로 보관한다.
/// SwiftPM `GET .../{version}/Package.swift` 응답을 객체 스토리지 없이 직접 서빙하고, 303 fallback과
/// alternate Link 도출을 위해 릴리스별 tools-version 집합을 제공한다.
///
/// 정체성: (release_id, swift_tools_version) 복합 유일. 기본(무버전) 매니페스트는
/// `swift_tools_version = NULL`이며 릴리스당 정확히 1개(`is_default = true`, 부분 유니크 인덱스).
/// `swift_tools_version`은 ``SwiftToolsVersion`` 정규형(예: "5.9")으로 저장한다 — "5.9"와 "5.9.0"이
/// 같은 행으로 수렴해 alternate 정렬·303 best-match가 결정적이다. 발행된 매니페스트는 불변이다
/// (Configure에서 `ImmutableModelMiddleware<ManifestDocument>` 등록).
public final class ManifestDocument: Model, @unchecked Sendable {
    public static let schema = "manifest_documents"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "release_id")
    public var release: Release

    /// swift-tools-version 정규형(예: "5.9"). 기본 매니페스트는 NULL.
    @OptionalField(key: "swift_tools_version")
    public var swiftToolsVersion: String?

    /// 매니페스트 원문(인라인). content-type `text/x-swift`로 서빙된다.
    @Field(key: "content")
    public var content: String

    /// 무버전 기본 Package.swift 여부. 릴리스당 정확히 1개만 true.
    @Field(key: "is_default")
    public var isDefault: Bool

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    /// 매니페스트 문서를 생성한다. 기본 매니페스트는 `swiftToolsVersion = nil, isDefault = true`,
    /// 버전별 매니페스트는 `swiftToolsVersion != nil, isDefault = false` 여야 한다(CHECK가 강제).
    /// ``SwiftToolsVersion``을 받아 정규형 문자열로 저장한다(비정규 "5.9.0" 등을 사전 차단).
    /// - Throws: content가 비어 있으면 ``ManifestDocumentError``.
    public init(
        id: UUID? = nil,
        releaseID: Release.IDValue,
        swiftToolsVersion: SwiftToolsVersion? = nil,
        content: String,
        isDefault: Bool
    ) throws {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestDocumentError.emptyContent
        }
        self.id = id
        self.$release.id = releaseID
        self.swiftToolsVersion = swiftToolsVersion?.description
        self.content = content
        self.isDefault = isDefault
    }
}

/// `manifest_documents` 테이블 생성. (release, swift_tools_version) 복합 유일 + 릴리스당 기본 1개.
public struct CreateManifestDocument: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(ManifestDocument.schema)
            .id()
            .field("release_id", .uuid, .required, .references(Release.schema, "id", onDelete: .cascade))
            .field("swift_tools_version", .string)
            .field("content", .string, .required)
            .field("is_default", .bool, .required)
            .field("created_at", .datetime)
            .unique(on: "release_id", "swift_tools_version")
            .create()

        if let sql = database as? any SQLDatabase {
            // 콘텐츠는 비어 있을 수 없다(매니페스트 본문 보장).
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_content_present
                CHECK (length(btrim(content, E' \\t\\n\\r\\f\\x0B')) > 0)
                """).run()
            // 기본/버전별 정합성: is_default면 swift_tools_version IS NULL, 아니면 NOT NULL.
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_default_shape
                CHECK (
                    (is_default = true AND swift_tools_version IS NULL)
                    OR (is_default = false AND swift_tools_version IS NOT NULL)
                )
                """).run()
            // swift-tools-version 정규형(존재 시): major.minor[.patch], 선행 0 금지, patch는 비-0
            // (정규형은 patch 0을 생략하므로 '5.9.0'은 거부 — SwiftToolsVersion.description과 일치).
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_tools_version_canonical
                CHECK (
                    swift_tools_version IS NULL
                    OR swift_tools_version ~ '^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(\\.[1-9][0-9]*)?$'
                )
                """).run()
            // 릴리스당 기본 매니페스트는 정확히 1개(부분 유니크 인덱스).
            try await sql.raw("""
                CREATE UNIQUE INDEX manifest_one_default_per_release
                ON manifest_documents (release_id)
                WHERE is_default = true
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(ManifestDocument.schema).delete()
    }
}

/// ``ManifestDocument`` 구성 실패 사유.
public enum ManifestDocumentError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 매니페스트 content가 비어 있음.
    case emptyContent

    public var description: String {
        switch self {
        case .emptyContent:
            return "매니페스트 content는 비어 있을 수 없습니다."
        }
    }
}
