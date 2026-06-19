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
        try Self.validateInvariants(swiftToolsVersion: swiftToolsVersion, filename: filename, content: content, isDefault: isDefault)
        self.id = id
        self.$release.id = releaseID
        self.swiftToolsVersion = swiftToolsVersion
        self.filename = filename
        self.content = content
        self.isDefault = isDefault
    }

    /// 매니페스트 문서 불변식을 검증한다(throwing init과 ``ManifestDocumentMiddleware``가 공유 — 빈
    /// `init()` + 필드 대입/bulk import 경로에서도 영속 경계에서 동일 불변식이 강제된다). 순수 검증.
    static func validateInvariants(swiftToolsVersion: String?, filename: String, content: String, isDefault: Bool) throws {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestDocumentError.emptyContent
        }
        guard isDefault == (swiftToolsVersion == nil) else {
            throw ManifestDocumentError.inconsistentDefault
        }
        // 파일명은 SwiftPM이 인식하는 형식만 허용한다(SE-0292 §4.3): 기본은 정확히 "Package.swift",
        // 버전별은 "Package@swift-<digits[.digits...]>.swift".
        guard isRecognizedFilename(filename, isDefault: isDefault) else {
            throw ManifestDocumentError.invalidFilename(filename)
        }
        if let declared = swiftToolsVersion {
            // 선언값은 major.minor[.patch] 형식이어야 한다.
            guard let declaredVersion = try? SwiftToolsVersion(declared) else {
                throw ManifestDocumentError.invalidToolsVersion(declared)
            }
            // 버전별 매니페스트는 본문 첫 줄에 **파싱 가능한** `// swift-tools-version:` 선언이 있어야 하며
            // 선언값과 의미상 일치해야 한다(SE-0292 §4.3 alternate swift-tools-version 불변식). 디렉티브가
            // 없거나 파싱 불가하면 거부(잘못된 호환성 광고 차단).
            guard let token = SwiftToolsVersion.declaredToken(inFirstLineOf: content),
                  let inContent = try? SwiftToolsVersion(token) else {
                throw ManifestDocumentError.missingToolsDirective
            }
            if inContent != declaredVersion {
                throw ManifestDocumentError.toolsVersionMismatch(declared: declared, inContent: token)
            }
            // 파일명 토큰(Package@swift-<token>.swift, bare major 허용 "4"="4.0")도 선언 버전과 의미상
            // 일치해야 한다 — 정확 filename 매칭(?swift-version=X)이 엉뚱한 매니페스트를 서빙하는 것을 방지.
            let fileToken = String(filename.dropFirst("Package@swift-".count).dropLast(".swift".count))
            guard let inFilename = SwiftToolsVersion.fromFilenameToken(fileToken), inFilename == declaredVersion else {
                throw ManifestDocumentError.filenameVersionMismatch(filename: filename, declared: declared)
            }
        }
    }

    /// SwiftPM이 인식하는 매니페스트 파일명인지: 기본은 "Package.swift", 버전별은
    /// "Package@swift-<digits>(.<digits>)*.swift".
    static func isRecognizedFilename(_ filename: String, isDefault: Bool) -> Bool {
        if isDefault { return filename == "Package.swift" }
        guard filename.hasPrefix("Package@swift-"), filename.hasSuffix(".swift") else { return false }
        let token = filename.dropFirst("Package@swift-".count).dropLast(".swift".count)
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        // SwiftPM은 Package@swift-<major>[.<minor>[.<patch>]].swift만 인식(1~3 컴포넌트).
        guard (1...3).contains(parts.count) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
                && !(part.count > 1 && part.first == "0")   // 선행 0 금지
        }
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
            // 정확 filename 매칭(?swift-version=X)이 모호하지 않도록 릴리스당 파일명도 유일.
            .unique(on: "release_id", "filename")
            .create()

        if let sql = database as? any SQLDatabase {
            // content는 비어 있을 수 없다.
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_content_present
                CHECK (length(btrim(content, E' \\t\\n\\r\\f\\x0B')) > 0)
                """).run()
            // filename은 SwiftPM이 인식하는 형식만(기본 'Package.swift', 버전별
            // 'Package@swift-<digits[.digits...]>.swift'). is_default와 정합.
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_filename_recognized
                CHECK (
                    (is_default = true AND filename = 'Package.swift')
                    OR (is_default = false AND filename ~ '^Package@swift-(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*)){0,2}\\.swift$')
                )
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
            // swift-tools-version 형식(존재 시): major.minor[.patch] 2~3 컴포넌트, 선행 0 금지
            // (선언값 verbatim — '4.0' 등 zero-patch 보존; bare major는 무효; SwiftToolsVersion 파서와 일치).
            try await sql.raw("""
                ALTER TABLE manifest_documents
                ADD CONSTRAINT manifest_tools_version_shape
                CHECK (
                    swift_tools_version IS NULL
                    OR swift_tools_version ~ '^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*))?$'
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

/// 모든 Fluent 저장 경로에서 매니페스트 불변식(파일명 형식·tools-version↔파일명↔본문 일치)을
/// 강제하는 미들웨어. 빈 `init()` + 필드 대입/bulk import로 비정합 매니페스트가 저장돼 잘못된 호환성을
/// 광고하는 것을 막는다(SQL 직접 삽입은 우회 — 다른 미들웨어 불변식과 동일한 경계).
public struct ManifestDocumentMiddleware: AsyncModelMiddleware {
    public init() {}

    public func create(model: ManifestDocument, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        try ManifestDocument.validateInvariants(swiftToolsVersion: model.swiftToolsVersion, filename: model.filename, content: model.content, isDefault: model.isDefault)
        try await next.create(model, on: db)
    }

    public func update(model: ManifestDocument, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        try ManifestDocument.validateInvariants(swiftToolsVersion: model.swiftToolsVersion, filename: model.filename, content: model.content, isDefault: model.isDefault)
        try await next.update(model, on: db)
    }
}

/// ``ManifestDocument`` 구성 실패 사유.
public enum ManifestDocumentError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 매니페스트 content가 비어 있음.
    case emptyContent
    /// 파일명이 인식되는 매니페스트 형식이 아님(기본 'Package.swift', 버전별 'Package@swift-X.swift').
    case invalidFilename(String)
    /// is_default와 swift_tools_version 유무가 불일치(기본↔NULL 정합성 위반).
    case inconsistentDefault
    /// swift_tools_version이 major.minor[.patch] 형식이 아님.
    case invalidToolsVersion(String)
    /// 버전별 매니페스트 본문 첫 줄에 파싱 가능한 `// swift-tools-version:` 선언이 없음.
    case missingToolsDirective
    /// 선언된 swift_tools_version이 매니페스트 본문 첫 줄의 선언과 불일치.
    case toolsVersionMismatch(declared: String, inContent: String)
    /// 파일명 토큰(Package@swift-X.swift)이 선언 swift_tools_version과 불일치.
    case filenameVersionMismatch(filename: String, declared: String)

    public var description: String {
        switch self {
        case .emptyContent:
            return "매니페스트 content는 비어 있을 수 없습니다."
        case .invalidFilename(let name):
            return "인식되지 않는 매니페스트 파일명 '\(name)': 기본은 'Package.swift', 버전별은 'Package@swift-<버전>.swift'여야 합니다."
        case .inconsistentDefault:
            return "기본 매니페스트는 swift_tools_version이 nil이고, 버전별 매니페스트는 nil이 아니어야 합니다."
        case .invalidToolsVersion(let raw):
            return "유효하지 않은 swift-tools-version '\(raw)': major.minor[.patch] 정수(선행 0 금지)여야 합니다."
        case .missingToolsDirective:
            return "버전별 매니페스트 본문 첫 줄에 파싱 가능한 '// swift-tools-version:' 선언이 있어야 합니다."
        case .toolsVersionMismatch(let declared, let inContent):
            return "swift-tools-version 불일치: 선언값 '\(declared)'이 매니페스트 본문의 '\(inContent)'과 다릅니다."
        case .filenameVersionMismatch(let filename, let declared):
            return "파일명 '\(filename)'의 버전 토큰이 선언 swift-tools-version '\(declared)'과 다릅니다."
        }
    }
}
