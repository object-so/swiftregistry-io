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

    @Test("JFrog base URL은 HTTPS만 허용하고 사설/루프백/링크로컬 호스트를 거부한다(SSRF 방어)")
    func jfrogRejectsPrivateAndInsecureHosts() throws {
        let orgID = UUID()
        let ok = try JFrogIntegration(
            organizationID: orgID, name: "prod", baseURL: "https://acme.jfrog.io/artifactory/api/swift/swift-virtual/",
            repositoryKey: "swift-virtual", storeType: .virtual, authReference: .environmentVariable("JFROG_TOKEN")
        )
        // 후행 슬래시는 정규화되어 제거된다.
        #expect(ok.baseURL == "https://acme.jfrog.io/artifactory/api/swift/swift-virtual")
        #expect(ok.authReference == .environmentVariable("JFROG_TOKEN"))

        // HTTP는 거부(HTTPS 강제).
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "http", baseURL: "http://acme.jfrog.io/artifactory",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // 자격증명(userinfo) 거부.
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "cred", baseURL: "https://token@acme.jfrog.io/x",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // query/fragment(토큰 벡터) 거부.
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "q", baseURL: "https://acme.jfrog.io/x?token=secret",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // 빈 URL 거부.
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "empty", baseURL: "   ",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // localhost류 거부.
        for host in ["https://localhost/x", "https://foo.localhost/x", "https://bar.local/x"] {
            #expect(throws: JFrogIntegrationError.self) {
                _ = try JFrogIntegration(organizationID: orgID, name: "local", baseURL: host,
                                          repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
            }
        }
        // IPv4 사설/루프백/링크로컬(클라우드 메타데이터 169.254.169.254 포함) 거부.
        for ip in ["127.0.0.1", "10.0.0.5", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254", "0.0.0.0", "100.64.0.1"] {
            #expect(throws: JFrogIntegrationError.self) {
                _ = try JFrogIntegration(organizationID: orgID, name: "priv", baseURL: "https://\(ip)/x",
                                          repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
            }
        }
        // 비정규 숫자 표기(선행 0·정수·8진·16진·축약·**혼합 16진**)는 이 파서가 IP로 인식하지
        // 못하지만 리졸버는 전부 127.0.0.1로 정규화한다 — 검증기·해석기 불일치를 남기지 않도록 거부한다.
        for host in ["127.0.0.01", "2130706433", "0x7f000001", "127.1", "0177.0.0.1", "1.2.3.4.5",
                     "0x7f.0.0.1", "0x7f.1", "127.0x0.0.1", "0x7F.0X0.0.1",
                     // 클라우드 메타데이터를 혼합 진법으로 감춘 형태 + `0x`가 끝 라벨에 오는 형태.
                     "0xa9.0xfe.0xa9.0xfe", "127.0.0.0x1", "0177.0.0.0x1", "0x7f.0x0.0x0.0x1"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) {
                _ = try JFrogIntegration(organizationID: orgID, name: "numeric", baseURL: "https://\(host)/x",
                                          repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
            }
        }
        // 정규 점십진 표기는 영향받지 않는다 — 공인은 통과, 사설은 SSRF 사유로 거부.
        #expect(throws: Never.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "canon", baseURL: "https://8.8.8.8/x",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) {
            _ = try JFrogIntegration(organizationID: orgID, name: "canonpriv", baseURL: "https://127.0.0.1/x",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // IPv6 루프백/링크로컬/ULA/site-local/IPv4-mapped/6to4/NAT64 거부.
        // 뒤 셋은 IPv4를 내장·별칭하는 범위라 임베디드 주소를 꺼내 사설 여부를 판정해야 한다
        // (`2002:7f00:0001::` = 6to4로 감싼 127.0.0.1, `64:ff9b::7f00:1` = NAT64로 감싼 127.0.0.1).
        for host in ["[::1]", "[fe80::1]", "[fc00::1]", "[fec0::1]", "[::ffff:127.0.0.1]",
                     "[::ffff:169.254.169.254]", "[2002:7f00:0001::]", "[2002:a9fe:a9fe::]", "[64:ff9b::7f00:1]",
                     // IPv4-compatible(RFC 4291 §2.5.5.1, 폐지)과 IPv4-translated/SIIT — 둘 다
                     // `::/64` 접두 뒤 마지막 32비트가 IPv4다. mapped(`::ffff:`)만 잡으면 샌다.
                     "[::127.0.0.1]", "[::169.254.169.254]", "[::ffff:0:169.254.169.254]", "[::ffff:0:127.0.0.1]",
                     // local-use NAT64 접두(RFC 8215) — `64:ff9b:1:7f00:0:100::`은 RFC 6052 /48
                     // 레이아웃으로 127.0.0.1을 담는다. 레이아웃이 배포마다 달라 블록째 거부한다.
                     "[64:ff9b:1:7f00:0:100::]", "[64:ff9b:1::1]", "[64:ff9b:1:a9fe:0:a9fe::]"] {
            #expect(throws: JFrogIntegrationError.self) {
                _ = try JFrogIntegration(organizationID: orgID, name: "v6", baseURL: "https://\(host)/x",
                                          repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
            }
        }
        // 공인 IP 리터럴 자체는 허용(사설 대역이 아니면 통과).
        #expect(throws: Never.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "pubip", baseURL: "https://8.8.8.8/x",
                                      repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // 공인 IPv4 로 실제 연결되는 표기(mapped·well-known NAT64)와 6to4 는 통과 — 과잉 거부 방지.
        // 폐지된 IPv4-compatible(`::a.b.c.d`)과 SIIT(`::ffff:0:a.b.c.d`)는 글로벌 주소가 아니므로 통과시키지 않는다
        // (아래 zone-id 테스트의 거부 목록에서 확인한다).
        for host in ["[::ffff:8.8.8.8]", "[2002:0808:0808::]", "[64:ff9b::808:808]"] {
            #expect(throws: Never.self) {
                _ = try JFrogIntegration(organizationID: orgID, name: "pubv6", baseURL: "https://\(host)/x",
                                          repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
            }
        }
    }

    @Test("JFrog repository key 형식을 검증한다")
    func jfrogValidatesRepositoryKey() throws {
        let orgID = UUID()
        #expect(throws: Never.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "ok", baseURL: "https://acme.jfrog.io/x",
                                      repositoryKey: "swift-virtual_01", storeType: .virtual, authReference: .keychainReference("k"))
        }
        // 빈 키 거부.
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "empty", baseURL: "https://acme.jfrog.io/x",
                                      repositoryKey: "", storeType: .virtual, authReference: .keychainReference("k"))
        }
        // 특수문자로 시작하거나 공백을 포함하면 거부.
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "bad", baseURL: "https://acme.jfrog.io/x",
                                      repositoryKey: "-bad", storeType: .virtual, authReference: .keychainReference("k"))
        }
        #expect(throws: JFrogIntegrationError.self) {
            _ = try JFrogIntegration(organizationID: orgID, name: "space", baseURL: "https://acme.jfrog.io/x",
                                      repositoryKey: "has space", storeType: .virtual, authReference: .keychainReference("k"))
        }
    }

    @Test("JFrog 인증 참조는 세 종류 모두 라운드트립하고 토큰 값 자체를 담지 않는다")
    func jfrogAuthReferenceRoundTrips() throws {
        let orgID = UUID()
        let byEnv = try JFrogIntegration(organizationID: orgID, name: "env", baseURL: "https://acme.jfrog.io/x",
                                          repositoryKey: "k", storeType: .remote, authReference: .environmentVariable("JFROG_TOKEN"))
        #expect(byEnv.authReference == .environmentVariable("JFROG_TOKEN"))
        #expect(byEnv.authReferenceKind == "environmentVariable")
        #expect(byEnv.authReferenceValue == "JFROG_TOKEN")

        let byKeychain = try JFrogIntegration(organizationID: orgID, name: "kc", baseURL: "https://acme.jfrog.io/x",
                                               repositoryKey: "k", storeType: .local, authReference: .keychainReference("swiftregistry-jfrog"))
        #expect(byKeychain.authReference == .keychainReference("swiftregistry-jfrog"))

        let bySecret = try JFrogIntegration(organizationID: orgID, name: "sec", baseURL: "https://acme.jfrog.io/x",
                                             repositoryKey: "k", storeType: .virtual, authReference: .serverSecretID("secret-123"))
        #expect(bySecret.authReference == .serverSecretID("secret-123"))
    }

    @Test("JFrog base URL은 대괄호 호스트가 IPv6로 파싱되지 않으면 거부한다(zone-id SSRF 우회 차단)")
    func jfrogRejectsScopedAndMalformedIPv6Literals() throws {
        let orgID = UUID()
        func make(_ url: String) throws -> JFrogIntegration {
            try JFrogIntegration(organizationID: orgID, name: "v6", baseURL: url,
                                 repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // zone identifier가 붙으면 `parseIPv6`가 실패해 DNS 이름으로 오인되던 경로. URL에서는 `%`가
        // `%25`로 인코딩되므로 두 표기 모두 링크로컬로 판정돼야 한다.
        for host in ["[fe80::1%25eth0]", "[fe80::1%eth0]", "[::1%25lo0]", "[fc00::1%25eth0]"] {
            #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://\(host)/artifactory") }
        }
        // 대괄호 authority는 RFC 3986상 IPv6 리터럴뿐이다 — 파싱되지 않으면 호스트명으로 통과시키지 않는다.
        for host in ["[not-an-ip]", "[acme.jfrog.io]", "[%25eth0]", "[]"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make("https://\(host)/artifactory") }
        }
        // `::`는 최소 한 개의 0 그룹을 대체해야 한다 — 8개 그룹이 이미 다 있는데 `::`가 붙으면 잘못된 표기.
        for host in ["[1:2:3:4:5:6:7:8::]", "[::1:2:3:4:5:6:7:8]", "[1:2:3:4:5:6:7::8]"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make("https://\(host)/artifactory") }
        }
        // 압축 표기가 실제로 그룹을 줄이는 정상 입력은 계속 통과한다.
        #expect(throws: Never.self) { _ = try make("https://[2606:4700:4700::1111]/artifactory") }
        // 문서용·프로토콜 할당 같은 특수 용도 대역은 공개 엔드포인트가 아니다(사내망에서 라우팅될 수 있다).
        for host in ["[2001:db8::1]", "[3fff::1]", "[2001::1]", "[100::1]", "192.0.2.10", "198.51.100.7", "203.0.113.9", "192.88.99.1"] {
            #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://\(host)/artifactory") }
        }
        // 임베디드 IPv4는 **마지막 32비트**에만 올 수 있다(RFC 4291 §2.2 form 3). 중간에 오면
        // 점 표기가 2그룹으로 확장돼 총 8그룹을 채우며 통과해 버린다.
        for host in ["[127.0.0.1:1:2:3:4:5:6]", "[::ffff:127.0.0.1:1]", "[127.0.0.1::]"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make("https://\(host)/artifactory") }
        }
        // 마지막에 오는 정상 임베디드 IPv4는 계속 인식된다(사설 대역이므로 SSRF로 거부).
        #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://[::ffff:127.0.0.1]/artifactory") }
        #expect(throws: Never.self) { _ = try make("https://[::ffff:8.8.8.8]/artifactory") }
        #expect(throws: Never.self) { _ = try make("https://[64:ff9b::8.8.8.8]/artifactory") }
        // 192.0.0.0/24 와 192.0.2.0/24 만 특수 용도다 — 같은 /16 의 다른 주소는 일반 공인 주소.
        #expect(throws: Never.self) { _ = try make("https://192.0.8.1/artifactory") }
        #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://[64:ff9b::10.0.0.1]/artifactory") }
        #expect(throws: Never.self) { _ = try make("https://[2606:4700:4700:0:0:0:8.8.8.8]/artifactory") }
        // 글로벌 유니캐스트(2000::/3) 밖의 IPv6 는 예약 공간이다 — 열거되지 않은 대역도 공개로 보지 않는다.
        // 마지막 32비트가 공인 IPv4 처럼 읽혀도 mapped·NAT64 표기가 아니면 예약 공간의 IPv6 다.
        for host in ["[1:2:3:4:5:6:8.8.8.8]", "[4000::1]", "[5f00::1]", "[8000::1]", "[e000::1]",
                     "[::dead:beef:8.8.8.8]", "[::8.8.8.8]", "[::ffff:0:8.8.8.8]", "[64:ff9b:1::8.8.8.8]"] {
            #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://\(host)/artifactory") }
        }
    }

    @Test("JFrog base URL은 후행 루트 점(FQDN 표기)을 정규화한 뒤 판정한다")
    func jfrogNormalizesTrailingRootDot() throws {
        let orgID = UUID()
        func make(_ url: String) throws -> JFrogIntegration {
            try JFrogIntegration(organizationID: orgID, name: "fqdn", baseURL: url,
                                 repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // `localhost.`는 루트까지 명시한 정규 FQDN 표기이며 동일하게 루프백으로 해석된다.
        // 후행 점을 제거하지 않으면 문자열 비교가 전부 빗나가 SSRF 가드를 그대로 통과한다.
        for host in ["localhost.", "foo.localhost.", "bar.local."] {
            #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://\(host)/artifactory") }
        }
        // IP 리터럴도 같은 표기가 가능하므로 함께 정규화된다.
        for host in ["127.0.0.1.", "169.254.169.254.", "10.0.0.5."] {
            #expect(throws: JFrogIntegrationError.privateOrLoopbackHost) { _ = try make("https://\(host)/artifactory") }
        }
        // 공인 호스트의 FQDN 표기는 계속 허용된다.
        #expect(throws: Never.self) { _ = try make("https://acme.jfrog.io./artifactory") }
        // 비-리터럴 호스트의 퍼센트 인코딩은 호스트 난독화 벡터라 거부한다(`%31%32%37...` → 127.x).
        #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make("https://%31%32%37.0.0.1/artifactory") }
        // 손으로 쓴 authority 스캐너가 `/`가 아닌 구분자를 호스트에 흡수해 통과시키던 형태 —
        // Foundation `URL(string:)`은 nil을 반환하므로 저장돼도 실제로 쓸 수 없는 값이 된다.
        for url in ["https://acme.jfrog.io\\artifactory", "https://acme.jfrog.io|x", "https://acme.jfrog.io^x"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make(url) }
        }
        // 공인 IPv6 리터럴은 zone-id 없이 그대로 허용된다.
        #expect(throws: Never.self) { _ = try make("https://[2001:4860:4860::8888]/artifactory") }
    }

    @Test("JFrog base URL은 비-ASCII 호스트를 거부한다(IDNA 정규화 우회 차단)")
    func jfrogRejectsNonASCIIHosts() throws {
        let orgID = UUID()
        func make(_ url: String) throws -> JFrogIntegration {
            try JFrogIntegration(organizationID: orgID, name: "idna", baseURL: url,
                                 repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // 검증기와 실제 해석기가 서로 다른 문자열을 보는 것이 근본 문제다. 전각 숫자는 Swift의
        // `Character.isNumber`가 true로 보지만 `UInt8(_:)`는 ASCII만 파싱해 nil을 반환하므로
        // `parseIPv4`가 실패하고 호스트명으로 통과한다 — 그런데 Foundation `URL(string:)`은 IDNA
        // 정규화로 `127.0.0.1`을 만들어낸다. 표의문자 마침표도 `.` 분리에 걸리지 않아 같은 구멍이다.
        for host in ["１２７.０.０.１", "127。0。0。1", "ｌｏｃａｌｈｏｓｔ", "аcme.jfrog.io"] {
            #expect(throws: JFrogIntegrationError.invalidBaseURLForm) { _ = try make("https://\(host)/artifactory") }
        }
        // 국제화 도메인은 punycode(ASCII)로 제공해야 하며, 그 형태는 계속 허용된다.
        #expect(throws: Never.self) { _ = try make("https://xn--e1afmkfd.example.com/artifactory") }
        // 경로의 비-ASCII는 SSRF 판정과 무관하므로 제한하지 않는다(authority만 ASCII 강제).
        #expect(throws: Never.self) { _ = try make("https://acme.jfrog.io/artifactory/저장소") }
    }

    @Test("JFrog base URL은 포트를 검증한다(비숫자·범위 초과·빈 포트 거부)")
    func jfrogValidatesPort() throws {
        let orgID = UUID()
        func make(_ url: String) throws -> JFrogIntegration {
            try JFrogIntegration(organizationID: orgID, name: "port", baseURL: url,
                                 repositoryKey: "k", storeType: .virtual, authReference: .environmentVariable("T"))
        }
        // 이전에는 첫 콜론 이후를 통째로 버려 사용 불가 엔드포인트가 그대로 저장됐다.
        // 선행 0은 길이 제한 때문에 `:00443`은 통과하고 `:065535`는 거부되는 비일관이 있었다 —
        // 표기 자체를 거부해 일관성을 맞춘다.
        for authority in ["acme.jfrog.io:abc", "acme.jfrog.io:99999", "acme.jfrog.io:", "acme.jfrog.io:0",
                          "acme.jfrog.io:8443x", "acme.jfrog.io:-1", "[2001:db8::1]:abc", "[2001:db8::1]:70000",
                          "acme.jfrog.io:00443", "acme.jfrog.io:065535", "acme.jfrog.io:08443"] {
            #expect(throws: JFrogIntegrationError.invalidPort) { _ = try make("https://\(authority)/artifactory") }
        }
        // 유효 포트는 통과하고 정규화 후에도 보존된다.
        let withPort = try make("https://acme.jfrog.io:8443/artifactory/")
        #expect(withPort.baseURL == "https://acme.jfrog.io:8443/artifactory")
        #expect(throws: Never.self) { _ = try make("https://[2001:4860:4860::8888]:65535/artifactory") }
    }

    @Test("JFrog 인증 참조 식별자가 비어 있으면 거부한다")
    func jfrogRejectsEmptyAuthReference() throws {
        let orgID = UUID()
        func make(_ reference: JFrogAuthReference) throws -> JFrogIntegration {
            try JFrogIntegration(organizationID: orgID, name: "auth", baseURL: "https://acme.jfrog.io/x",
                                 repositoryKey: "k", storeType: .virtual, authReference: reference)
        }
        // 자격증명을 해석할 수 없는 행이 영속되는 것을 막는다(세 종류 전부).
        for reference in [JFrogAuthReference.environmentVariable(""), .keychainReference(""), .serverSecretID(""),
                          .environmentVariable("   "), .keychainReference("\t\n")] {
            #expect(throws: JFrogIntegrationError.emptyAuthReference) { _ = try make(reference) }
        }
        // 주변 공백은 제거하고 저장한다.
        let trimmed = try make(.environmentVariable("  JFROG_TOKEN  "))
        #expect(trimmed.authReferenceValue == "JFROG_TOKEN")
        #expect(trimmed.authReference == .environmentVariable("JFROG_TOKEN"))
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
        #expect(JFrogIntegration.schema == "jfrog_integrations")
        #expect(Token.schema == "tokens")
        #expect(AuditEvent.schema == "audit_events")
    }

    @Test("마이그레이션 레지스트리는 FK 의존 순서로 제공하고 추가 컬럼은 테이블 생성 뒤에 온다")
    func migrationRegistryOrdered() {
        let migrations = RegistryPersistence.migrations().map { "\(type(of: $0))" }
        let supplyChainMigrations = [
            "CreateReleaseProvenance",
            "CreateReleaseSBOM",
            "CreateCandidateReleaseEvidence",
            "CreatePublishSupplyChainPolicy",
            "IdentifySupplyChainReviewEvidence",
            "AddCandidateOSVConsent",
            "RecordCandidateAdvisoryDatabase",
            "AddReleasePolicyEvaluation",
            "AddReleasePublishAuthorization",
            "AllowPendingOperatorPaymentAudit",
        ]
        #expect(Array(migrations.suffix(supplyChainMigrations.count)) == supplyChainMigrations)
        #expect(Set(migrations).count == migrations.count)
        let withTrustedPublishCredentials = Array(migrations.dropLast(supplyChainMigrations.count))
        #expect(withTrustedPublishCredentials.count == 70)
        #expect(withTrustedPublishCredentials.last == "CreateTrustedPublishCredentials")
        #expect(Set(withTrustedPublishCredentials).count == withTrustedPublishCredentials.count)
        let withTrustedPublishingTokenUses = Array(withTrustedPublishCredentials.dropLast())
        #expect(withTrustedPublishingTokenUses.count == 69)
        #expect(withTrustedPublishingTokenUses.last == "CreateTrustedPublishingTokenUses")
        #expect(Set(withTrustedPublishingTokenUses).count == withTrustedPublishingTokenUses.count)
        let withProtectedBillingOrganization = Array(withTrustedPublishingTokenUses.dropLast())
        #expect(withProtectedBillingOrganization.count == 68)
        #expect(withProtectedBillingOrganization.last == "ProtectBillingOrderOrganization")
        #expect(Set(withProtectedBillingOrganization).count == withProtectedBillingOrganization.count)
        let withDeliveryUsageIndexes = Array(withProtectedBillingOrganization.dropLast())
        #expect(withDeliveryUsageIndexes.count == 67)
        #expect(withDeliveryUsageIndexes.last == "AddDownloadDeliveryUsageIndexes")
        #expect(Set(withDeliveryUsageIndexes).count == withDeliveryUsageIndexes.count)
        let withSpoolReadiness = Array(withDeliveryUsageIndexes.dropLast())
        #expect(withSpoolReadiness.count == 66)
        #expect(withSpoolReadiness.last == "AddDownloadDeliverySpoolReadiness")
        #expect(Set(withSpoolReadiness).count == withSpoolReadiness.count)
        let withSpoolCheckpoint = Array(withSpoolReadiness.dropLast())
        #expect(withSpoolCheckpoint.count == 65)
        #expect(withSpoolCheckpoint.last == "CreateDownloadDeliverySpoolCheckpoint")
        #expect(Set(withSpoolCheckpoint).count == withSpoolCheckpoint.count)
        let withBillingCutover = Array(withSpoolCheckpoint.dropLast())
        #expect(withBillingCutover.count == 64)
        #expect(withBillingCutover.last == "CreateDownloadTransferBillingCutover")
        #expect(Set(withBillingCutover).count == withBillingCutover.count)
        let withDeliveryEvents = Array(withBillingCutover.dropLast())
        #expect(withDeliveryEvents.count == 63)
        #expect(withDeliveryEvents.last == "CreateDownloadDeliveryEvents")
        #expect(Set(withDeliveryEvents).count == withDeliveryEvents.count)
        let withTransferReferences = Array(withDeliveryEvents.dropLast())
        #expect(withTransferReferences.count == 62)
        #expect(withTransferReferences.last == "CreateDownloadTransferReferences")
        #expect(Set(withTransferReferences).count == withTransferReferences.count)
        let withScheduledJobLease = Array(withTransferReferences.dropLast())
        #expect(withScheduledJobLease.count == 61)
        #expect(withScheduledJobLease.last == "AddScheduledJobLease")
        #expect(Set(withScheduledJobLease).count == withScheduledJobLease.count)
        let withCancellation = Array(withScheduledJobLease.dropLast())
        #expect(withCancellation.count == 60)
        #expect(withCancellation.last == "CreateOperatorPaymentCancellation")
        let withQuarantine = Array(withCancellation.dropLast())
        #expect(withQuarantine.count == 59)
        #expect(withQuarantine.last == "CreateReleaseQuarantine")
        let withAuditReason = Array(withQuarantine.dropLast())
        #expect(withAuditReason.count == 58)
        #expect(withAuditReason.last == "AddOperatorAuditReason")
        let withBootstrap = Array(withAuditReason.dropLast())
        #expect(withBootstrap.count == 57)
        #expect(withBootstrap.last == "CreateOperatorBootstrap")
        #expect(Set(withBootstrap).count == withBootstrap.count)
        let withOperators = Array(withBootstrap.dropLast())
        #expect(withOperators.count == 56)
        #expect(withOperators.last == "CreateOperatorAccounts")
        #expect(Set(withOperators).count == withOperators.count)
        // Keep the complete pre-operator contract unchanged when appending the isolated realm.
        let current = Array(withOperators.dropLast())
        #expect(current.count == 55)
        #expect(current.last == "AddAuthenticationChallengeContext")
        let accepted = Array(current.dropLast())
        #expect(accepted.count == 54)
        #expect(accepted.last == "CreateSocialLogin")
        // Preserve every assertion for the accepted prefix when appending a migration.
        let names = Array(accepted.dropLast())
        #expect(names.count == 53)
        func index(_ name: String) -> Int { names.firstIndex(of: name) ?? Int.max }
        #expect(names.first == "CreateOrganization")
        #expect(names.last == "CreateBillingUsageInvoices")
        #expect(index("CreateMembership") < index("CreateTeams"))
        #expect(index("CreateTeams") < index("CreatePackageAccess"))
        #expect(index("CreatePackage") < index("CreatePackageAccess"))
        #expect(index("CreateToken") < index("CreatePackageAccess"))
        #expect(index("CreateOrganization") < index("CreateSSOIdentity"))
        #expect(index("CreateUser") < index("CreateSSOIdentity"))
        #expect(index("CreateOrganizationSubscription") < index("AddBillingState"))
        #expect(index("AddBillingState") < index("EncryptBillingKeys"))
        #expect(index("CreateOrganizationSubscription") < index("CreateBillingConfirmation"))
        #expect(index("CreateBillingConfirmation") < index("AddBillingRequestIdentity"))
        #expect(index("CreateOrganizationSubscription") < index("AddBillingRequestIdentity"))
        #expect(index("AddBillingRequestIdentity") < index("CreateBillingUsageInvoices"))
        #expect(index("CreateTransferRecord") < index("CreateBillingUsageInvoices"))
        #expect(names.suffix(11) == ["AddBillingState", "EncryptBillingKeys", "AddReleaseMetadata", "AddPackageSearch", "CreatePublishJob", "AddPasskeyRelyingParty", "CreateTeams", "CreatePackageAccess", "CreateBillingConfirmation", "AddBillingRequestIdentity", "CreateBillingUsageInvoices"])
        #expect(index("EncryptBillingKeys") < index("AddReleaseMetadata"))
        #expect(index("AddReleaseMetadata") < index("AddPackageSearch"))
        #expect(index("AddPackageSearch") < index("CreatePublishJob"))
        #expect(index("CreateOrganization") < index("CreatePublishJob"))
        // 결제·계정 보안 테이블(#105 이후)은 기존 끝(CreateAccountEmailVerification) 뒤에 append한다.
        #expect(Array(names.dropLast(12).suffix(11)) == ["CreateOrganizationSubscription", "CreateTransferRecord", "CreateJobRun",
                                           "CreateUsageRollup", "CreateBillingWebhookEvent", "CreateAccountTeamSecurity", "AddTOTPLockout", "CreateSigningCertificateRevocation", "CreateObservation", "AddMirrorAdminScope", "CreateOrganizationSSO"])
        #expect(names.dropLast(28).last == "EnforceAuditEventImmutability")
        #expect(names.dropLast(27).last == "AddAuditEventOutcome")
        #expect(names.dropLast(26).last == "CreateSigningCertificateRequest")
        #expect(index("CreateSigningCertificate") < index("CreateSigningCertificateRequest"))
        #expect(index("CreateSigningCertificateRequest") < index("CreateArtifactStorageClaims"))
        #expect(names.dropLast(23).last == "CreateAccountEmailVerification")
        #expect(index("CreateUser") < index("CreateAccountEmailVerification"))
        #expect(index("CreateUser") < index("CreateAccountActionToken"))
        #expect(index("AddAuditEventIP") < index("EnforceAuditEventImmutability"))
        #expect(index("CreateOrganization") < index("CreateMembership"))
        #expect(index("CreateUser") < index("CreateMembership"))
        #expect(index("CreateOrganization") < index("CreatePackageScope"))
        #expect(index("CreatePackageScope") < index("CreatePackage"))
        #expect(index("CreatePackage") < index("CreateRelease"))
        #expect(index("CreateRelease") < index("CreateArtifact"))
        #expect(names.dropLast(25).last == "CreateArtifactStorageClaims")
        #expect(index("CreateArtifact") < index("CreateArtifactStorageClaims"))
        #expect(index("CreateRelease") < index("CreateReleaseSignature"))
        #expect(index("CreatePackage") < index("CreatePackageSigningPolicy"))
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
        // 서명 테이블(#87)은 organizations 를 FK 참조하므로 CreateOrganization 뒤에 온다.
        #expect(index("CreateOrganization") < index("CreateSigningCertificate"))
        #expect(index("CreateOrganization") < index("CreateSigningTrustRoot"))
        // sessions는 users를 FK 참조하므로 CreateUser 뒤에 온다.
        #expect(index("CreateUser") < index("CreateSession"))
        // JFrog 연동(Phase 8 #79)은 organizations를 FK 참조하므로 CreateOrganization 뒤에 온다.
        #expect(index("CreateOrganization") < index("CreateJFrogIntegration"))
        #expect(index("CreateAccountTeamSecurity") < index("AddPasskeyRelyingParty"))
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
        #expect(TokenScope.mirrorAdmin.rawValue == "mirror:admin")
        #expect(TokenScope.allCases.count == 9)
        #expect(MirrorKind.git.rawValue == "git")
    }
}
