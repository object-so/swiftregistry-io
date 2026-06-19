import FluentKit
import Foundation
import SQLKit

/// 한 릴리스의 매니페스트 원문(Package.swift / Package@swift-X.swift)을 인라인 TEXT로 보관한다.
/// SwiftPM `GET .../{version}/Package.swift` 응답을 객체 스토리지 없이 직접 서빙하고, 303 fallback과
/// alternate Link 도출을 위해 릴리스별 tools-version 집합을 제공한다.
///
/// 정체성: (release_id, swift_tools_version) 복합 유일. 기본(무버전) 매니페스트는
/// `swift_tools_version = NULL`이며 릴리스당 정확히 1개(`is_default = true`, 부분 유니크 인덱스).
///
/// SE-0292 §4.3 정합: `filename`은 아카이브 내 **실제 매니페스트 파일명**(예: `Package@swift-4.swift`),
/// `swift_tools_version`은 매니페스트가 **선언한** tools 버전(예: `4.0`)이다 — 둘은 다를 수 있으므로
/// 모두 verbatim 저장한다(정규형 합성 금지). 발행된 매니페스트는 불변이다
/// (Configure에서 `ImmutableModelMiddleware<ManifestDocument>` 등록).
public final class ManifestDocument: Model, @unchecked Sendable {
    public static let schema = "manifest_documents"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "release_id")
    public var release: Release

    /// 매니페스트가 선언한 swift-tools-version(verbatim, 예: "4.0"). 기본 매니페스트는 NULL.
    @OptionalField(key: "swift_tools_version")
    public var swiftToolsVersion: String?

    /// 아카이브 내 실제 매니페스트 파일명(예: "Package.swift", "Package@swift-4.swift").
    @Field(key: "filename")
    public var filename: String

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
    /// `swiftToolsVersion`(존재 시)은 ``SwiftToolsVersion`` 형식(1~3 컴포넌트, 선행 0 금지)이어야 하며
    /// 선언값 그대로 저장된다(비교는 파싱해서 수행). `filename`은 verbatim 보존된다.
    /// - Throws: 형식/정합성 위반 시 ``ManifestDocumentError``.
    public init(
        id: UUID? = nil,
        releaseID: Release.IDValue,
        swiftToolsVersion: String? = nil,
        filename: String,
        content: String,
        isDefault: Bool
    ) throws {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestDocumentError.emptyContent
        }
        guard !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestDocumentError.emptyFilename
        }
        guard isDefault == (swiftToolsVersion == nil) else {
            throw ManifestDocumentError.inconsistentDefault
        }
        if let declared = swiftToolsVersion {
            guard (try? SwiftToolsVersion(declared)) != nil else {
                throw ManifestDocumentError.invalidToolsVersion(declared)
            }
        }
        self.id = id
        self.$release.id = releaseID
        self.swiftToolsVersion = swiftToolsVersion
        self.filename = filename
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
            .field("filename", .string, .required)
            .field("content", .string, .required)
            .field("is_default", .bool, .required)
            .field("created_at", .datetime)
            .unique(on: "release_id", "swift_tools_version")
            .create()

        if let sql = database as? any SQLDatabase {
            // content·filename은 비어 있을 수 없다.
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_content_present
                CHECK (length(btrim(content, E' \\t\\n\\r\\f\\x0B')) > 0)
                """).run()
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_filename_present
                CHECK (length(btrim(filename, E' \\t\\n\\r\\f\\x0B')) > 0)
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
            // swift-tools-version 형식(존재 시): major[.minor[.patch]] 1~3 컴포넌트, 선행 0 금지
            // (선언값 verbatim — '4.0' 등 zero-patch도 보존; SwiftToolsVersion 파서와 일치).
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_tools_version_shape
                CHECK (
                    swift_tools_version IS NULL
                    OR swift_tools_version ~ '^(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*)){0,2}$'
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
    /// 매니페스트 filename이 비어 있음.
    case emptyFilename
    /// is_default와 swift_tools_version 유무가 불일치(기본↔NULL 정합성 위반).
    case inconsistentDefault
    /// swift_tools_version이 major[.minor[.patch]] 형식이 아님.
    case invalidToolsVersion(String)

    public var description: String {
        switch self {
        case .emptyContent:
            return "매니페스트 content는 비어 있을 수 없습니다."
        case .emptyFilename:
            return "매니페스트 filename은 비어 있을 수 없습니다."
        case .inconsistentDefault:
            return "기본 매니페스트는 swift_tools_version이 nil이고, 버전별 매니페스트는 nil이 아니어야 합니다."
        case .invalidToolsVersion(let raw):
            return "유효하지 않은 swift-tools-version '\(raw)': major[.minor[.patch]] 정수(선행 0 금지)여야 합니다."
        }
    }
}
