import FluentKit
import Foundation

/// 조직의 업스트림 미러 설정(Git 또는 레지스트리 미러). `(organization, name)` 으로 유일.
public final class MirrorProfile: Model, @unchecked Sendable {
    public static let schema = "mirror_profiles"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    /// 조직 내 식별 이름.
    @Field(key: "name")
    public var name: String

    /// 미러 종류. String raw value로 저장.
    @Field(key: "kind")
    public var kind: MirrorKind

    /// 업스트림 엔드포인트 URL.
    @Field(key: "upstream_url")
    public var upstreamURL: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 미러 프로필을 생성한다. upstream URL에 **자격증명(userinfo)** 이 있으면 거부한다 — 토큰/비밀번호가
    /// 1차 DB·백업·덤프에 평문으로 새지 않게 한다(자격증명은 별도 시크릿 저장소에 둔다).
    /// - Throws: 자격증명이 포함되면 ``MirrorProfileError/credentialsNotAllowed``.
    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue,
        name: String,
        kind: MirrorKind,
        upstreamURL: String
    ) throws {
        guard !Self.containsCredentials(upstreamURL) else {
            throw MirrorProfileError.credentialsNotAllowed
        }
        // query/fragment는 토큰을 실어 나를 수 있어 거부한다(`?access_token=...`).
        guard !upstreamURL.contains("?"), !upstreamURL.contains("#") else {
            throw MirrorProfileError.unexpectedComponent
        }
        self.id = id
        self.$organization.id = organizationID
        self.name = name
        self.kind = kind
        self.upstreamURL = upstreamURL
    }

    /// upstream URL이 자격증명(userinfo)을 담고 있는가. **password(userinfo의 콜론)는 스킴·형식과
    /// 무관하게 거부**하고, http/https는 user만 있어도(토큰 가능) 거부한다. ssh/scp의 `git@`(user만)은
    /// 허용한다. URLComponents에 의존하지 않고 authority를 직접 파싱한다(scp `user:pass@host:path`를
    /// URLComponents가 scheme로 오인해 놓치는 문제 회피).
    static func containsCredentials(_ urlString: String) -> Bool {
        let schemeRange = urlString.range(of: "://")
        let afterScheme = schemeRange.map { urlString[$0.upperBound...] } ?? urlString[...]
        // authority = 첫 '/' 이전. path 안의 '@'는 무시한다.
        let authority = afterScheme.prefix { $0 != "/" }
        guard let at = authority.lastIndex(of: "@") else { return false }
        let userinfo = authority[..<at]
        // password(콜론)는 어떤 스킴이든 거부.
        if userinfo.contains(":") { return true }
        // http/https의 user-only(토큰 가능)도 거부.
        if let schemeRange {
            let scheme = urlString[..<schemeRange.lowerBound].lowercased()
            if scheme == "http" || scheme == "https" { return true }
        }
        return false
    }
}

/// `mirror_profiles` 테이블 생성. (organization, name) 복합 유일.
public struct CreateMirrorProfile: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(MirrorProfile.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("kind", .string, .required)
            .field("upstream_url", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "organization_id", "name")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(MirrorProfile.schema).delete()
    }
}

/// ``MirrorProfile`` 구성 실패 사유.
public enum MirrorProfileError: Error, Equatable, Sendable, CustomStringConvertible {
    /// upstream URL에 자격증명(userinfo)이 포함됨.
    case credentialsNotAllowed
    /// upstream URL에 query/fragment 등 부적절한 구성요소가 포함됨(토큰 벡터).
    case unexpectedComponent

    public var description: String {
        switch self {
        case .credentialsNotAllowed:
            return "미러 upstream URL에 자격증명(userinfo)을 포함할 수 없습니다. 시크릿은 별도로 저장하세요."
        case .unexpectedComponent:
            return "미러 upstream URL에 query/fragment를 포함할 수 없습니다(토큰 누출 방지)."
        }
    }
}
