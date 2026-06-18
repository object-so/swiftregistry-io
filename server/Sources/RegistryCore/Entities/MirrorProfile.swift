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
        self.id = id
        self.$organization.id = organizationID
        self.name = name
        self.kind = kind
        self.upstreamURL = upstreamURL
    }

    /// upstream URL이 자격증명(userinfo)을 담고 있는가. password는 모든 스킴에서, http/https userinfo는
    /// 토큰일 수 있어 거부 대상으로 본다(ssh의 `git@`처럼 user만 있는 건 허용).
    static func containsCredentials(_ urlString: String) -> Bool {
        if let components = URLComponents(string: urlString) {
            if components.password != nil { return true }
            if let scheme = components.scheme?.lowercased(),
               scheme == "http" || scheme == "https", components.user != nil {
                return true
            }
            return false
        }
        // 파싱 불가(scp 유사 `[user[:pass]@]host:path`): authority의 `user:pass@` 패턴만 자격증명으로 본다.
        guard let at = urlString.firstIndex(of: "@") else { return false }
        let authority = urlString[..<at]
        let afterScheme = authority.range(of: "://").map { authority[$0.upperBound...] } ?? authority[...]
        return afterScheme.contains(":")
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

    public var description: String {
        switch self {
        case .credentialsNotAllowed:
            return "미러 upstream URL에 자격증명(userinfo)을 포함할 수 없습니다. 시크릿은 별도로 저장하세요."
        }
    }
}
