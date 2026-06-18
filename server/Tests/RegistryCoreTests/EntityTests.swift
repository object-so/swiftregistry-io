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

    @Test("토큰 scope 라운드트립 + 소유자(조직/사용자) 필수")
    func tokenScopesAndOwner() throws {
        let token = try Token(userID: UUID(), name: "ci", tokenHash: "deadbeef", scopes: [.read, .write])
        #expect(token.scopesRaw == "read,write")
        #expect(token.scopes == [.read, .write])
        token.scopes = [.admin]
        #expect(token.scopesRaw == "admin")
        // 소유자 없는 토큰은 거부.
        #expect(throws: TokenError.self) {
            _ = try Token(name: "orphan", tokenHash: "x", scopes: [.admin])
        }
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

    @Test("마이그레이션 레지스트리는 11개를 FK 의존 순서로 제공한다")
    func migrationRegistryOrdered() {
        let names = RegistryPersistence.migrations().map { "\(type(of: $0))" }
        #expect(names.count == 11)
        func index(_ name: String) -> Int { names.firstIndex(of: name) ?? Int.max }
        #expect(names.first == "CreateOrganization")
        #expect(index("CreateOrganization") < index("CreateMembership"))
        #expect(index("CreateUser") < index("CreateMembership"))
        #expect(index("CreateOrganization") < index("CreatePackageScope"))
        #expect(index("CreatePackageScope") < index("CreatePackage"))
        #expect(index("CreatePackage") < index("CreateRelease"))
        #expect(index("CreateRelease") < index("CreateArtifact"))
        #expect(index("CreatePackage") < index("CreateRepositoryMapping"))
    }

    @Test("enum raw value가 안정적이다(DB·로그 호환)")
    func enumRawValuesStable() {
        #expect(MembershipRole.owner.rawValue == "owner")
        #expect(MembershipRole.allCases.count == 3)
        #expect(ArtifactKind.sourceArchive.rawValue == "source_archive")
        #expect(TokenScope.write.rawValue == "write")
        #expect(MirrorKind.git.rawValue == "git")
    }
}
