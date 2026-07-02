import FluentKit
import Foundation
import SQLKit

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
        // 선행/후행 공백을 먼저 제거한다(" https://..." 가 스킴 검사를 우회하는 것 방지).
        let trimmed = upstreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.validateUpstreamURL(trimmed, kind: kind)
        self.id = id
        self.$organization.id = organizationID
        self.name = name
        self.kind = kind
        self.upstreamURL = trimmed
    }

    /// upstream URL 정책 검증(자격증명·query/fragment 금지). 모든 저장 경로에서 공유한다(init + 미들웨어).
    /// 선행/후행 공백이 스킴 검사를 우회하지 못하도록 **내부에서 trim** 후 검사한다.
    static func validateUpstreamURL(_ url: String, kind: MirrorKind) throws {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MirrorProfileError.emptyUpstreamURL }
        // URL에 **내부 공백/제어문자**가 있으면 무효다(예: 경로의 공백) — DB CHECK(`!~ '[[:space:]]'`)도 거부하므로
        // init에서 먼저 걸러 저장 경로가 500 대신 형식 오류(422)로 매핑되게 한다.
        guard !trimmed.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else {
            throw MirrorProfileError.invalidUpstreamForm
        }
        guard hasUsableForm(trimmed, kind: kind) else { throw MirrorProfileError.invalidUpstreamForm }
        guard !containsCredentials(trimmed) else { throw MirrorProfileError.credentialsNotAllowed }
        guard !trimmed.contains("?"), !trimmed.contains("#") else { throw MirrorProfileError.unexpectedComponent }
    }

    /// kind에 맞는 사용 가능한 미러 upstream 형식인가. registry는 http(s)만(레지스트리 클라이언트는
    /// HTTP 전송), git은 http(s)/ssh/git URL 또는 scp `user@host:path`(경로 필수)를 허용한다.
    /// 스킴 URL은 **비어 있지 않은 authority**를, scp는 **비어 있지 않은 경로**를 요구한다.
    static func hasUsableForm(_ url: String, kind: MirrorKind) -> Bool {
        if let range = url.range(of: "://") {
            let scheme = url[..<range.lowerBound].lowercased()
            let authority = url[range.upperBound...].prefix { $0 != "/" }
            guard isValidAuthority(authority) else { return false }
            switch kind {
            case .registry: return scheme == "https" || scheme == "http"
            case .git: return ["https", "http", "ssh", "git"].contains(scheme)
            }
        }
        // 스킴 없음: scp 형식은 git 미러만, 콜론 뒤 경로가 비어 있지 않아야 한다.
        guard kind == .git else { return false }
        return url.range(of: #"^[^/@:]+@[^/@:]+:.+"#, options: .regularExpression) != nil
    }

    /// authority(`[user@]host[:port]`)가 유효한가: 공백 없음 + 비어 있지 않은 host + (포트가 있으면)
    /// 1–65535 범위의 숫자(`https://:443`·`host:abc`·`host:99999` 거부).
    static func isValidAuthority(_ authority: Substring) -> Bool {
        guard !authority.isEmpty, !authority.contains(where: \.isWhitespace) else { return false }
        let hostPort = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
        guard !hostPort.isEmpty else { return false }  // userinfo만 있고 host가 빈 경우(ssh://git@/...) 거부

        let portString: Substring?
        if hostPort.hasPrefix("[") {
            guard let close = hostPort.firstIndex(of: "]"), close != hostPort.index(after: hostPort.startIndex) else {
                return false  // 빈 IPv6 또는 닫는 ] 없음
            }
            let afterBracket = hostPort[hostPort.index(after: close)...]
            if afterBracket.isEmpty { portString = nil }
            else if afterBracket.hasPrefix(":") { portString = afterBracket.dropFirst() }
            else { return false }
        } else if let colon = hostPort.firstIndex(of: ":") {
            guard colon != hostPort.startIndex else { return false }  // host 비어 있음
            portString = hostPort[hostPort.index(after: colon)...]
        } else {
            portString = nil
        }

        if let portString {
            guard let port = Int(portString), (1...65535).contains(port) else { return false }
        }
        return true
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
        // user-only userinfo: ssh(또는 스킴 없는 scp `git@host:path`)만 허용하고, 그 외 스킴
        // (http/https/git 등)은 토큰일 수 있어 거부한다.
        if let schemeRange {
            return urlString[..<schemeRange.lowerBound].lowercased() != "ssh"
        }
        return false  // 스킴 없음 = scp git@host:path → 허용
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

        // raw SQL 경로 백스톱: query/fragment와 user:password@ 자격증명을 DB가 거부한다
        // (http/https의 token-as-user는 init/미들웨어가 처리).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE mirror_profiles
                ADD CONSTRAINT mirror_upstream_no_secrets
                CHECK (
                    length(upstream_url) > 0
                    AND upstream_url = btrim(upstream_url, E' \\t\\n\\r\\f\\x0B')
                    AND upstream_url !~ '[[:space:]]'
                    AND upstream_url NOT LIKE '%?%'
                    AND upstream_url NOT LIKE '%#%'
                    AND upstream_url !~ '://[^/@]*:[^/@]*@'
                    AND upstream_url !~ '^[^/@]*:[^/@]*@'
                    AND upstream_url !~* '^(https?|git)://[^/@]+@'
                    AND (
                        (kind = 'registry' AND upstream_url ~* '^https?://([^/@]*@)?(\\[[^/]+\\]|[^/@:]+)(:(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3}))?(/.*)?$')
                        OR (kind = 'git' AND (
                            upstream_url ~* '^(https?|ssh|git)://([^/@]*@)?(\\[[^/]+\\]|[^/@:]+)(:(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3}))?(/.*)?$'
                            OR upstream_url ~ '^[^/@:]+@[^/@:]+:.+'
                        ))
                    )
                )
                """).run()
            // kind는 String 컬럼이므로 알려진 값만 허용한다.
            try await sql.raw("""
                ALTER TABLE mirror_profiles
                ADD CONSTRAINT mirror_kind_known
                CHECK (kind IN ('git', 'registry'))
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(MirrorProfile.schema).delete()
    }
}

/// 모든 Fluent 저장 경로(빈 init + `.save()`, seed/import 포함)에서 upstream URL 정책을 강제하는
/// 미들웨어. throwing 편의 init을 우회하더라도 자격증명/query가 저장되지 않게 한다.
public struct MirrorProfileMiddleware: AsyncModelMiddleware {
    public init() {}

    public func create(model: MirrorProfile, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        model.upstreamURL = model.upstreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        try MirrorProfile.validateUpstreamURL(model.upstreamURL, kind: model.kind)
        try await next.create(model, on: db)
    }

    public func update(model: MirrorProfile, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        model.upstreamURL = model.upstreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        try MirrorProfile.validateUpstreamURL(model.upstreamURL, kind: model.kind)
        try await next.update(model, on: db)
    }
}

/// ``MirrorProfile`` 구성 실패 사유.
public enum MirrorProfileError: Error, Equatable, Sendable, CustomStringConvertible {
    /// upstream URL에 자격증명(userinfo)이 포함됨.
    case credentialsNotAllowed
    /// upstream URL에 query/fragment 등 부적절한 구성요소가 포함됨(토큰 벡터).
    case unexpectedComponent
    /// upstream URL이 비어 있음(엔드포인트 없음).
    case emptyUpstreamURL
    /// 사용 가능한 형식이 아님(허용 스킴 https/http/ssh/git 또는 scp `user@host:path`가 아님).
    case invalidUpstreamForm

    public var description: String {
        switch self {
        case .credentialsNotAllowed:
            return "미러 upstream URL에 자격증명(userinfo)을 포함할 수 없습니다. 시크릿은 별도로 저장하세요."
        case .unexpectedComponent:
            return "미러 upstream URL에 query/fragment를 포함할 수 없습니다(토큰 누출 방지)."
        case .emptyUpstreamURL:
            return "미러 upstream URL이 비어 있습니다."
        case .invalidUpstreamForm:
            return "미러 upstream URL 형식이 유효하지 않습니다(https/http/ssh/git 또는 scp git@host:path)."
        }
    }
}
