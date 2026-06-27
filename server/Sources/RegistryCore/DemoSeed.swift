import FluentKit

/// 데모 데이터 시드. **멱등**하게(유니크 키로 find-or-create) 데모 org/user/membership/scope/
/// package/release/artifact/repositoryMapping을 생성한다. 트랜잭션으로 묶어 원자적으로 적용한다.
///
/// 아티팩트 콘텐츠의 객체 스토리지(S3/MinIO) 업로드는 Phase 1 범위 밖이다 — 여기서는 무결성
/// 메타데이터(체크섬·크기·스토리지 키)만 채운다.
public enum DemoSeed {
    public static func run(on database: any Database) async throws {
        try await database.transaction { db in
            let organization = try await findOrCreateOrganization(slug: "demo", name: "Demo Organization", on: db)
            let organizationID = try organization.requireID()

            let user = try await findOrCreateUser(email: "demo@swiftregistry.io", name: "Demo User", on: db)
            try await ensureMembership(userID: try user.requireID(), organizationID: organizationID, role: .owner, on: db)

            let scope = try await findOrCreateScope(try Scope("demo"), organizationID: organizationID, on: db)
            let package = try await findOrCreatePackage(try PackageName("example"), scopeID: try scope.requireID(), on: db)
            let packageID = try package.requireID()

            _ = try await findOrCreateRelease(try SemanticVersion("1.0.0"), packageID: packageID, on: db)
            try await ensureRepositoryMapping(packageID: packageID,
                                              url: try RepositoryURL("https://github.com/demo/example"), on: db)
            // 아티팩트는 시드하지 않는다: 실제 S3/MinIO 업로드가 없는 placeholder는 (release,kind) 유니크 +
            // 불변 미들웨어 때문에 이후 실제 아카이브로 교체할 수 없어 데모 publish 실험을 막는다.
        }
    }

    private static func findOrCreateOrganization(slug: String, name: String, on db: any Database) async throws -> Organization {
        if let existing = try await Organization.query(on: db).filter(\.$slug == slug).first() {
            return existing
        }
        let organization = try Organization(name: name, slug: slug)
        try await organization.create(on: db)
        return organization
    }

    private static func findOrCreateUser(email: String, name: String, on db: any Database) async throws -> User {
        let normalized = email.lowercased()
        if let existing = try await User.query(on: db).filter(\.$email == normalized).first() {
            return existing
        }
        let user = User(email: email, name: name)
        try await user.create(on: db)
        return user
    }

    private static func ensureMembership(
        userID: User.IDValue, organizationID: Organization.IDValue, role: MembershipRole, on db: any Database
    ) async throws {
        if let existing = try await Membership.query(on: db)
            .filter(\.$user.$id == userID)
            .filter(\.$organization.$id == organizationID)
            .first() {
            guard existing.role == role else { throw DemoSeedError.membershipRoleConflict(existing.role) }
            return
        }
        try await Membership(userID: userID, organizationID: organizationID, role: role).create(on: db)
    }

    private static func findOrCreateScope(_ scope: Scope, organizationID: Organization.IDValue, on db: any Database) async throws -> PackageScope {
        if let existing = try await PackageScope.query(on: db).filter(\.$name == scope.value).first() {
            // scope 이름은 전역 유일하므로, 다른 org가 이미 소유 중이면 교차 테넌트 시드를 막기 위해 실패한다.
            guard existing.$organization.id == organizationID else {
                throw DemoSeedError.scopeOwnedByAnotherOrganization(scope.value)
            }
            return existing
        }
        let model = PackageScope(organizationID: organizationID, scope: scope)
        try await model.create(on: db)
        return model
    }

    private static func findOrCreatePackage(_ name: PackageName, scopeID: PackageScope.IDValue, on db: any Database) async throws -> Package {
        if let existing = try await Package.query(on: db)
            .filter(\.$scope.$id == scopeID)
            .filter(\.$name == name.value)
            .first() {
            return existing
        }
        // 데모 패키지는 명시적으로 **public** — 신규 Package 기본은 private(fail-safe)이므로, 지정하지 않으면
        // 데모가 익명 read에서 404가 된다(#50 read 인증 강제 도입).
        let model = Package(scopeID: scopeID, name: name, visibility: .public)
        try await model.create(on: db)
        return model
    }

    private static func findOrCreateRelease(_ version: SemanticVersion, packageID: Package.IDValue, on db: any Database) async throws -> Release {
        if let existing = try await Release.query(on: db)
            .filter(\.$package.$id == packageID)
            .filter(\.$version == version.precedenceDescription)
            .first() {
            return existing
        }
        let model = Release(packageID: packageID, version: version)
        try await model.create(on: db)
        return model
    }

    private static func ensureRepositoryMapping(packageID: Package.IDValue, url: RepositoryURL, on db: any Database) async throws {
        if let existing = try await RepositoryMapping.query(on: db).filter(\.$package.$id == packageID).first() {
            // package당 매핑은 1개. 다른 정규형이 이미 있으면 약속된 URL을 못 만들므로 실패한다.
            guard existing.canonicalURL == url.canonical else {
                throw DemoSeedError.repositoryMappingConflict(existing: existing.canonicalURL, expected: url.canonical)
            }
            return
        }
        try await RepositoryMapping(packageID: packageID, repositoryURL: url).create(on: db)
    }
}

/// 데모 시드 충돌 사유(기존 데이터가 시드 가정과 어긋남 — 조용한 교차 테넌트 변경 대신 실패).
public enum DemoSeedError: Error, Equatable, Sendable, CustomStringConvertible {
    case scopeOwnedByAnotherOrganization(String)
    case membershipRoleConflict(MembershipRole)
    case repositoryMappingConflict(existing: String, expected: String)

    public var description: String {
        switch self {
        case .scopeOwnedByAnotherOrganization(let name):
            return "스코프 '\(name)'가 이미 다른 조직 소유입니다 — 데모 시드를 적용할 수 없습니다."
        case .membershipRoleConflict(let role):
            return "데모 사용자의 기존 멤버십 역할이 '\(role.rawValue)'라 owner 시드와 충돌합니다."
        case .repositoryMappingConflict(let existing, let expected):
            return "데모 패키지에 이미 다른 저장소 매핑('\(existing)')이 있어 '\(expected)' 시드와 충돌합니다."
        }
    }
}
