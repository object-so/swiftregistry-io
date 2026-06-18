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

    @Test("원본 표기는 보존하되 정규형으로 동등성을 판정한다")
    func preservesOriginal() throws {
        let url = try RepositoryURL("https://github.com/Apple/swift-NIO.git")
        #expect(url.original == "https://github.com/Apple/swift-NIO.git")
        #expect(url.canonical == "https://github.com/apple/swift-nio")
    }

    @Test("host·path가 없거나 빈 입력은 거부한다",
          arguments: ["", "   ", "https://github.com", "https://github.com/", "not a url"])
    func rejectsInvalid(_ raw: String) {
        #expect(throws: (any Error).self) { _ = try RepositoryURL(raw) }
    }
}
