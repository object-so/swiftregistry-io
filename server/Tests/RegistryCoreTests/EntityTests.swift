import FluentKit
import Foundation
import Testing
@testable import RegistryCore

@Suite("Entities & persistence")
struct EntityTests {
    @Test("값 타입으로 생성한 엔티티는 정규형을 저장한다")
    func storesNormalizedValues() throws {
        let orgID = UUID()
        let scope = PackageScope(organizationID: orgID, scope: try Scope("Mona"))
        #expect(scope.name == "mona")
        #expect(scope.$organization.id == orgID)

        let pkg = Package(scopeID: UUID(), name: try PackageName("LinkedList"))
        #expect(pkg.name == "linkedlist")

        let packageID = UUID()
        let release = Release(packageID: packageID, version: try SemanticVersion("1.2.3-rc.1"))
        #expect(release.version == "1.2.3-rc.1")
        #expect(release.isYanked == false)

        let mapping = RepositoryMapping(
            packageID: packageID,
            repositoryURL: try RepositoryURL("git@github.com:Apple/Swift-NIO.git")
        )
        #expect(mapping.canonicalURL == "https://github.com/apple/swift-nio")
    }

    @Test("릴리스는 build 메타데이터를 제외한 precedence 정규형을 저장한다")
    func releaseStoresPrecedenceVersion() throws {
        let packageID = UUID()
        let ios = Release(packageID: packageID, version: try SemanticVersion("1.0.0+ios"))
        let linux = Release(packageID: packageID, version: try SemanticVersion("1.0.0+linux"))
        // build만 다른 버전은 같은 정규형 → 유니크 키가 동일 릴리스로 본다.
        #expect(ios.version == "1.0.0")
        #expect(linux.version == "1.0.0")
        #expect(try Release(packageID: packageID, version: try SemanticVersion("1.2.3-rc.1+abc")).version == "1.2.3-rc.1")
    }

    @Test("토큰: scope 라운드트립 + 소유자 필수 + SHA-256 해시 검증")
    func tokenValidation() throws {
        let validHash = String(repeating: "a", count: 64)
        let token = try Token(userID: UUID(), name: "ci", tokenHash: validHash, scopes: [.read, .write])
        #expect(token.scopesRaw == "read,write")
        #expect(token.scopes == [.read, .write])
        token.scopes = [.admin]
        #expect(token.scopesRaw == "admin")
        // 소유자 없는 토큰은 거부.
        #expect(throws: TokenError.self) {
            _ = try Token(name: "orphan", tokenHash: validHash, scopes: [.admin])
        }
        // 평문 토큰(비-SHA256)은 거부.
        #expect(throws: TokenError.self) {
            _ = try Token(userID: UUID(), name: "bad", tokenHash: "deadbeef", scopes: [.read])
        }
    }

    @Test("아티팩트: SHA-256 checksum과 비음수 byteSize를 강제한다")
    func artifactIntegrity() throws {
        let releaseID = UUID()
        let checksum = String(repeating: "0", count: 64)
        let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive,
                                    checksum: checksum, byteSize: 1024, storageKey: "k/1.zip")
        #expect(artifact.checksum == checksum)
        #expect(artifact.byteSize == 1024)
        #expect(throws: ArtifactError.self) {
            _ = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: "abc", byteSize: 1, storageKey: "k")
        }
        #expect(throws: ArtifactError.self) {
            _ = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: -1, storageKey: "k")
        }
        #expect(throws: ArtifactError.self) {
            _ = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: 1, storageKey: "  ")
        }
    }

    @Test("감사 이벤트는 비정규화 라벨로 귀속을 보존하고, ID에는 라벨을 요구한다")
    func auditDenormalizedLabels() throws {
        let event = try AuditEvent(organizationID: UUID(), organizationLabel: "acme",
                                   actorID: UUID(), actorLabel: "mona@example.com",
                                   action: "package.publish", subject: "acme.linkedlist")
        #expect(event.organizationLabel == "acme")
        #expect(event.actorLabel == "mona@example.com")
        // ID를 주면 라벨도 필수(setNull 후 귀속 보존).
        #expect(throws: AuditEventError.self) {
            _ = try AuditEvent(organizationID: UUID(), action: "x", subject: "y")
        }
        #expect(throws: AuditEventError.self) {
            _ = try AuditEvent(actorID: UUID(), action: "x", subject: "y")
        }
        // 빈/공백 라벨도 거부(귀속 보존 불가).
        #expect(throws: AuditEventError.self) {
            _ = try AuditEvent(organizationID: UUID(), organizationLabel: "   ", action: "x", subject: "y")
        }
        // ID 없이 라벨만(또는 둘 다 없음)은 허용.
        #expect(throws: Never.self) {
            _ = try AuditEvent(action: "system.boot", subject: "-")
        }
    }

    @Test("조직 slug는 검증되고 소문자 정규형으로 저장된다")
    func organizationSlug() throws {
        let org = try Organization(name: "Acme Inc", slug: "Acme")
        #expect(org.slug == "acme")
        #expect(org.name == "Acme Inc")
        #expect(throws: OrganizationError.self) { _ = try Organization(name: "x", slug: "-bad") }
        #expect(throws: OrganizationError.self) { _ = try Organization(name: "x", slug: "has space") }
        #expect(throws: OrganizationError.self) { _ = try Organization(name: "x", slug: "") }
    }

    @Test("미러 upstream URL의 자격증명을 거부한다")
    func mirrorRejectsCredentials() throws {
        let orgID = UUID()
        let ok = try MirrorProfile(organizationID: orgID, name: "jfrog", kind: .registry,
                                   upstreamURL: "https://artifacts.example.com/repo")
        #expect(ok.upstreamURL == "https://artifacts.example.com/repo")
        // git@ (user만, ssh) 은 허용.
        #expect(throws: Never.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "git", kind: .git,
                                  upstreamURL: "git@github.com:apple/swift-nio.git")
        }
        // 토큰/비밀번호는 거부.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "tok", kind: .registry,
                                  upstreamURL: "https://token@artifacts.example.com/repo")
        }
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "pw", kind: .git,
                                  upstreamURL: "ssh://user:secret@host/org/repo")
        }
        // query/fragment(토큰 벡터)도 거부.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "q", kind: .registry,
                                  upstreamURL: "https://artifacts.example.com/repo?access_token=secret")
        }
        // 선행 공백으로 스킴 검사를 우회하려는 토큰 URL도 트림 후 거부.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "ws", kind: .registry,
                                  upstreamURL: " https://token@artifacts.example.com/repo")
        }
        // 빈/공백 upstream URL 거부.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "empty", kind: .git, upstreamURL: "   ")
        }
        // 사용 불가 형식(not-a-url, file://) 거부.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "bad", kind: .registry, upstreamURL: "not-a-url")
        }
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "file", kind: .git, upstreamURL: "file:///tmp/repo")
        }
        // git:// token-only도 거부(ssh git@만 허용).
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "gittok", kind: .git, upstreamURL: "git://token@mirror.example.com/org/repo")
        }
        // kind별 검증: registry는 http(s)만, git은 ssh/scp 허용.
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "regssh", kind: .registry, upstreamURL: "ssh://git@h.com/o/r")
        }
        #expect(throws: Never.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "gitssh", kind: .git, upstreamURL: "ssh://git@h.com/o/r")
        }
        // 빈 authority·scp 경로 없음 거부, .dev로 끝나는 정상 URL은 허용(회귀 방지).
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "noauth", kind: .registry, upstreamURL: "https://")
        }
        #expect(throws: MirrorProfileError.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "nopath", kind: .git, upstreamURL: "git@github.com:")
        }
        #expect(throws: Never.self) {
            _ = try MirrorProfile(organizationID: orgID, name: "dev", kind: .registry, upstreamURL: "https://example.dev/o/r")
        }
    }

    @Test("스키마 이름이 안정적이다")
    func schemaNamesStable() {
        #expect(Organization.schema == "organizations")
        #expect(User.schema == "users")
        #expect(Membership.schema == "memberships")
        #expect(PackageScope.schema == "scopes")
        #expect(Package.schema == "packages")
        #expect(Release.schema == "releases")
        #expect(Artifact.schema == "artifacts")
        #expect(RepositoryMapping.schema == "repository_mappings")
        #expect(MirrorProfile.schema == "mirror_profiles")
        #expect(Token.schema == "tokens")
        #expect(AuditEvent.schema == "audit_events")
    }

    @Test("마이그레이션 레지스트리는 FK 의존 순서로 제공하고 추가 컬럼은 테이블 생성 뒤에 온다")
    func migrationRegistryOrdered() {
        let names = RegistryPersistence.migrations().map { "\(type(of: $0))" }
        #expect(names.count == 19)
        func index(_ name: String) -> Int { names.firstIndex(of: name) ?? Int.max }
        #expect(names.first == "CreateOrganization")
        #expect(index("CreateOrganization") < index("CreateMembership"))
        #expect(index("CreateUser") < index("CreateMembership"))
        #expect(index("CreateOrganization") < index("CreatePackageScope"))
        #expect(index("CreatePackageScope") < index("CreatePackage"))
        #expect(index("CreatePackage") < index("CreateRelease"))
        #expect(index("CreateRelease") < index("CreateArtifact"))
        // ManifestDocument는 Release를 FK 참조하므로 CreateRelease 다음에 온다.
        #expect(index("CreateRelease") < index("CreateManifestDocument"))
        #expect(index("CreatePackage") < index("CreateRepositoryMapping"))
        // Phase 4 추가 컬럼 마이그레이션은 각자 대상 테이블의 Create 뒤에 와야 한다.
        #expect(index("CreateUser") < index("AddPasswordHashToUser"))
        #expect(index("CreateToken") < index("AddTokenUsageColumns"))
        #expect(index("CreateAuditEvent") < index("AddAuditEventIP"))
        // audit_events 조회 인덱스(#183)는 테이블 생성 뒤에 온다.
        #expect(index("CreateAuditEvent") < index("AddAuditEventOrgCreatedIndex"))
        // packages.visibility 추가 컬럼(#50)은 CreatePackage 뒤에 와야 한다(백필·DEFAULT가 테이블 실재 전제).
        #expect(index("CreatePackage") < index("AddPackageVisibility"))
        // tokens.scopes CHECK 확장은 CreateToken이 만든 제약을 drop+재정의하므로 그 뒤에 와야 한다.
        #expect(index("CreateToken") < index("WidenTokenScopeCheck"))
        // sessions는 users를 FK 참조하므로 CreateUser 뒤에 온다.
        #expect(index("CreateUser") < index("CreateSession"))
    }

    @Test("Phase 4 추가 인증 필드(password_hash·last_used_ip·revoked_at·ip)가 모델에 존재한다")
    func phase4AuthFieldsPresent() throws {
        let user = User(email: "a@b.com", name: "A", passwordHash: "argon2-hash")
        #expect(user.passwordHash == "argon2-hash")
        #expect(User(email: "c@d.com", name: "C").passwordHash == nil)   // 기본 NULL(점진적 signup)

        let token = try Token(userID: UUID(), name: "t",
                              tokenHash: String(repeating: "a", count: 64), scopes: [.read])
        #expect(token.lastUsedIP == nil)
        #expect(token.revokedAt == nil)
        token.lastUsedIP = "127.0.0.1"
        token.revokedAt = Date()
        #expect(token.lastUsedIP == "127.0.0.1")
        #expect(token.revokedAt != nil)

        let audit = try AuditEvent(action: "auth.login", subject: "user@example.com")
        #expect(audit.ip == nil)
        audit.ip = "10.0.0.1"
        #expect(audit.ip == "10.0.0.1")
    }

    @Test("enum raw value가 안정적이다(DB·로그 호환)")
    func enumRawValuesStable() {
        #expect(MembershipRole.owner.rawValue == "owner")
        #expect(MembershipRole.allCases.count == 3)
        #expect(ArtifactKind.sourceArchive.rawValue == "source_archive")
        #expect(TokenScope.write.rawValue == "write")
        // Phase 4 세분 스코프 raw value는 DB CHECK 정규식·저장 문자열과 정확히 일치해야 한다.
        #expect(TokenScope.packageRead.rawValue == "package:read")
        #expect(TokenScope.packagePublish.rawValue == "package:publish")
        #expect(TokenScope.packageAdmin.rawValue == "package:admin")
        #expect(TokenScope.orgRead.rawValue == "org:read")
        #expect(TokenScope.orgAdmin.rawValue == "org:admin")
        #expect(TokenScope.allCases.count == 8)
        #expect(MirrorKind.git.rawValue == "git")
    }
}
