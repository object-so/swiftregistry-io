import Testing
@testable import RegistryCore

@Suite("RepositoryURL")
struct RepositoryURLTests {
    @Test("https URL을 정규화한다(.git 제거, 소문자, 말미 슬래시 제거)",
          arguments: [
            "https://github.com/Apple/swift-NIO.git",
            "https://github.com/apple/swift-nio",
            "https://GitHub.com/apple/swift-nio/",
            "https://github.com/apple/swift-nio.git/",
          ])
    func normalizesHTTPS(_ raw: String) throws {
        #expect(try RepositoryURL(raw).canonical == "https://github.com/apple/swift-nio")
    }

    @Test("scp 유사 ssh·ssh://·git://·http:// 표기를 https 정규형으로 수렴시킨다",
          arguments: [
            "git@github.com:apple/swift-nio.git",
            "ssh://git@github.com/apple/swift-nio.git",
            "git://github.com/apple/swift-nio.git",
            "http://github.com/apple/swift-nio",
          ])
    func convergesAcrossSchemes(_ raw: String) throws {
        #expect(try RepositoryURL(raw).canonical == "https://github.com/apple/swift-nio")
    }

    @Test("같은 저장소의 서로 다른 표기는 충돌한다")
    func detectsConflict() throws {
        let https = try RepositoryURL("https://github.com/Apple/Swift-NIO.git")
        let ssh = try RepositoryURL("git@github.com:apple/swift-nio")
        #expect(https.conflicts(with: ssh))
        #expect(https == ssh)
    }

    @Test("다른 저장소는 충돌하지 않는다")
    func differentReposDoNotConflict() throws {
        let a = try RepositoryURL("https://github.com/apple/swift-nio")
        let b = try RepositoryURL("https://github.com/apple/swift-log")
        let c = try RepositoryURL("https://gitlab.com/apple/swift-nio")
        #expect(!a.conflicts(with: b))
        #expect(!a.conflicts(with: c))
    }

    @Test("자격증명이 섞인 입력도 정규형엔 토큰이 남지 않는다")
    func doesNotLeakUserInfo() throws {
        let url = try RepositoryURL("https://ghp_secrettoken@github.com/apple/swift-nio.git")
        #expect(url.canonical == "https://github.com/apple/swift-nio")
        #expect(!url.canonical.contains("ghp_secrettoken"))
    }

    @Test("password를 가진 URL은 거부한다")
    func rejectsPasswordCredentials() {
        #expect(throws: RepositoryURLError.self) {
            _ = try RepositoryURL("https://user:p4ssw0rd@github.com/apple/swift-nio.git")
        }
    }

    @Test("지원하지 않는 스킴은 거부한다", arguments: [
        "ftp://github.com/apple/swift-nio",
        "file:///Users/me/repo",
        "javascript:alert(1)",
    ])
    func rejectsUnsupportedSchemes(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("비표준 포트는 보존하고 기본 포트는 생략한다")
    func handlesPorts() throws {
        #expect(try RepositoryURL("https://git.example.com:8443/org/repo.git").canonical
                == "https://git.example.com:8443/org/repo")
        #expect(try RepositoryURL("https://github.com:443/apple/swift-nio").canonical
                == "https://github.com/apple/swift-nio")
        // 비표준 포트는 충돌하지 않는다.
        let custom = try RepositoryURL("https://git.example.com:8443/org/repo")
        let standard = try RepositoryURL("https://git.example.com/org/repo")
        #expect(!custom.conflicts(with: standard))
    }

    @Test("ssh:// scp형 콜론 경로(ssh://git@host:owner/repo)도 수렴시킨다")
    func handlesSSHColonPath() throws {
        let sshColon = try RepositoryURL("ssh://git@github.com:mona/LinkedList.git")
        #expect(sshColon.canonical == "https://github.com/mona/linkedlist")
        #expect(sshColon.conflicts(with: try RepositoryURL("git@github.com:mona/LinkedList.git")))
    }

    @Test("경로의 unreserved 퍼센트 이스케이프를 디코드해 등가 URL이 충돌하게 한다")
    func normalizesPercentEscapes() throws {
        let encoded = try RepositoryURL("https://github.com/apple/swift%2Dnio.git")
        #expect(encoded.canonical == "https://github.com/apple/swift-nio")
        #expect(encoded.conflicts(with: try RepositoryURL("https://github.com/apple/swift-nio")))
    }

    @Test("scp 경로의 숫자 owner는 포트로 오인하지 않는다")
    func preservesNumericScpOwner() throws {
        let scp = try RepositoryURL("git@github.com:123/repo.git")
        #expect(scp.canonical == "https://github.com/123/repo")
        #expect(scp.conflicts(with: try RepositoryURL("ssh://git@github.com/123/repo.git")))
    }

    @Test("http/https URL의 비숫자 포트는 경로로 재작성하지 않고 거부한다")
    func rejectsNonNumericPortOnHTTP() {
        #expect(throws: (any Error).self) { _ = try RepositoryURL("https://github.com:bad/org/repo") }
    }

    @Test("경로의 reserved 퍼센트 이스케이프는 디코드하지 않고 보존한다")
    func keepsReservedPercentEscapes() throws {
        let url = try RepositoryURL("https://github.com/org/repo%3Ftoken.git")
        #expect(!url.canonical.contains("?"))
        #expect(url.canonical == "https://github.com/org/repo%3ftoken")
    }

    @Test("범위를 벗어난 포트는 거부한다")
    func rejectsOutOfRangePort() {
        #expect(throws: RepositoryURLError.self) {
            _ = try RepositoryURL("https://git.example.com:999999999999/org/repo")
        }
    }

    @Test("IPv6 host는 대괄호로 보존한다")
    func preservesIPv6Host() throws {
        #expect(try RepositoryURL("https://[2001:db8::1]/org/repo").canonical
                == "https://[2001:db8::1]/org/repo")
        #expect(try RepositoryURL("https://[2001:db8::1]:8443/org/repo").canonical
                == "https://[2001:db8::1]:8443/org/repo")
    }

    @Test("owner/repo 2세그먼트 미만 경로는 거부한다",
          arguments: ["https://github.com/org", "https://github.com/org/.git", "git@github.com:repo"])
    func rejectsIncompletePath(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("명시적 빈 포트(host:/)는 거부한다",
          arguments: ["https://github.com:/org/repo", "https://[2001:db8::1]:/org/repo"])
    func rejectsEmptyPort(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try RepositoryURL(raw) }
    }

    @Test("scheme:path 형태(scp 아님)는 scp로 둔갑시키지 않고 거부한다",
          arguments: ["file:/Users/me/repo", "ftp:github.com/org/repo"])
    func rejectsSchemeOpaqueForms(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try RepositoryURL(raw) }
    }

    @Test("에러 메시지에 쿼리스트링 토큰을 노출하지 않는다")
    func redactsQueryStringInErrors() {
        do {
            _ = try RepositoryURL("https://github.com/org?access_token=supersecret")
            Issue.record("에러가 발생해야 합니다")
        } catch {
            #expect(!"\(error)".contains("supersecret"))
        }
    }

    @Test("경로 순회(.|..) 세그먼트는 리터럴·퍼센트 인코딩 모두 거부한다",
          arguments: [
            "https://github.com/allowed/%2e%2e/evil/repo.git",
            "https://github.com/a/../b",
            "https://github.com/./repo",
          ])
    func rejectsDotSegments(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("ssh:// 빈 포트(ssh://host:/...)는 scp로 둔갑시키지 않고 거부한다")
    func rejectsEmptySSHPort() {
        #expect(throws: (any Error).self) { _ = try RepositoryURL("ssh://git@github.com:/org/repo") }
    }

    @Test("host에 인코딩된 구분자(%2f 등)가 있으면 거부한다")
    func rejectsEncodedHostDelimiters() {
        #expect(throws: (any Error).self) { _ = try RepositoryURL("https://github.com%2fevil/org/repo") }
    }

    @Test("유효하지 않은 DNS 라벨 host를 거부한다",
          arguments: [
            "https://./org/repo",
            "https://github..com/org/repo",
            "https://-github.com/org/repo",
            "https://github-.com/org/repo",
          ])
    func rejectsInvalidDNSLabels(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("repo.git은 정규화하되 단독 /.git 세그먼트는 거부한다")
    func handlesGitSuffix() throws {
        #expect(try RepositoryURL("https://github.com/org/repo.git").canonical
                == "https://github.com/org/repo")
        #expect(throws: RepositoryURLError.self) {
            _ = try RepositoryURL("https://git.example.com/org/repo/.git")
        }
    }

    @Test("인코딩된 경로 구분자(%2F/%5C)는 거부한다",
          arguments: [
            "https://git.example.com/allowed/repo%2F..%2Fevil.git",
            "https://github.com/org%5Crepo.git",
          ])
    func rejectsEncodedPathSeparators(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("어느 위치의 단독 .git 세그먼트도 거부한다",
          arguments: [
            "https://git.example.com/org/repo/.git",
            "https://git.example.com/org/repo/.git/evil",
            "https://git.example.com/org/.git.git",
          ])
    func rejectsStandaloneGitSegmentAnywhere(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("유효하지 않은 IPv6 리터럴을 거부한다",
          arguments: ["https://[::::]/org/repo", "https://[1.2.3]/org/repo", "https://[gggg::1]/org/repo"])
    func rejectsInvalidIPv6(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("빈 경로 세그먼트(연속 슬래시·절대 scp 경로)는 거부한다",
          arguments: [
            "https://github.com/org//repo",
            "https://github.com//org/repo",
            "ssh://git@github.com:/org/repo",
          ])
    func rejectsEmptyPathSegments(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try RepositoryURL(raw) }
    }

    @Test("63옥텟을 넘는 DNS 라벨 host를 거부한다")
    func rejectsOversizedDNSLabel() {
        let label = String(repeating: "a", count: 64)
        #expect(throws: RepositoryURLError.self) {
            _ = try RepositoryURL("https://\(label).example.com/org/repo")
        }
    }

    @Test("http/https의 443은 생략하되 ssh/git의 443은 보존한다")
    func handles443PerScheme() throws {
        // http/https → 443은 중복 → 생략(등가 URL 충돌).
        let viaHTTP443 = try RepositoryURL("http://github.com:443/org/repo")
        #expect(viaHTTP443.canonical == "https://github.com/org/repo")
        #expect(viaHTTP443.conflicts(with: try RepositoryURL("https://github.com/org/repo")))
        // ssh의 443(SSH-over-443)은 비표준 포트 → 보존, https 기본과 충돌하지 않음.
        let sshOver443 = try RepositoryURL("ssh://git@example.com:443/org/repo")
        #expect(sshOver443.canonical == "https://example.com:443/org/repo")
        #expect(!sshOver443.conflicts(with: try RepositoryURL("https://example.com/org/repo")))
    }

    @Test("IPv6 host의 scp형 콜론 경로도 수렴시킨다")
    func handlesIPv6ScpColon() throws {
        let scp = try RepositoryURL("git@[2001:db8::1]:org/repo.git")
        #expect(scp.canonical == "https://[2001:db8::1]/org/repo")
        #expect(scp.conflicts(with: try RepositoryURL("ssh://git@[2001:db8::1]:org/repo")))
    }

    @Test("query/fragment를 가진 URL은 거부한다",
          arguments: [
            "https://git.example.com/org/repo?access_token=secret",
            "https://github.com/org/repo#frag",
          ])
    func rejectsQueryOrFragment(_ raw: String) {
        #expect(throws: RepositoryURLError.self) { _ = try RepositoryURL(raw) }
    }

    @Test("ssh:// 단일 라벨 host의 user 없는 scp도 수렴시킨다")
    func handlesSSHSingleLabelScp() throws {
        #expect(try RepositoryURL("ssh://gitlab:org/repo").canonical == "https://gitlab/org/repo")
        #expect(try RepositoryURL("ssh://gitlab:org/repo")
                .conflicts(with: try RepositoryURL("git@gitlab:org/repo")))
    }

    @Test("host·path가 없거나 빈 입력은 거부한다",
          arguments: ["", "   ", "https://github.com", "https://github.com/", "not a url"])
    func rejectsInvalid(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try RepositoryURL(raw) }
    }
}
