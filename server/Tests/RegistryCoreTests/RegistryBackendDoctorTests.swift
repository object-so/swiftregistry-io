import Foundation
import Testing
@testable import RegistryCore

@Suite("Doctor 백엔드 식별과 연결")
struct RegistryBackendDoctorTests {
    @Test func identification() {
        for suffix in ["virtual", "remote", "local"] {
            let result = RegistryBackend.identify("https://example.com/artifactory/api/swift/swift-" + suffix)
            #expect(result.kind == .jfrog)
            #expect(result.repositoryKey == "swift-" + suffix)
            #expect(result.layoutHint == suffix)
            #expect(result.description.contains("이름으로 추정"))
        }
        let unknown = RegistryBackend.identify("https://example.com/artifactory/api/swift/packages/")
        #expect(unknown.kind == .jfrog)
        #expect(unknown.layoutHint == nil)
        #expect(unknown.description.contains("알 수 없음"))
        for url in ["https://registry.example.com", "https://acme.jfrog.io/registry", "https://example.com/artifactory/api/swift/", "https://example.com/artifactory/api/swift/key/extra"] {
            #expect(RegistryBackend.identify(url).kind == .native)
        }
        let safe = RegistryBackend.identify("https://user:secret@example.com/artifactory/api/swift/key?token=secret#secret")
        #expect(safe.baseURL == "https://example.com/artifactory/api/swift/key")
        #expect(!safe.description.contains("secret"))
    }

    @Test func optInAndStatuses() async {
        let url = "https://example.com/artifactory/api/swift/key"
        let report = DiagnosticReport(items: [], jfrogURLs: [url])
        let secret = "doctor-secret-never-output"
        var calls = 0
        let skipped = await RegistryDoctor.checkConnections(report: report, enabled: false, token: secret, tokenHost: "example.com") { _, _ in
            calls += 1
            return 200
        }
        #expect(calls == 0)
        #expect(skipped == report)
        for (code, expected) in [(200, "ok"), (401, "unauthorized"), (403, "unauthorized"), (302, "unexpected")] {
            let checked = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: "example.com") { endpoint, token in
                #expect(endpoint == url)
                #expect(token == secret)
                calls += 1
                return code
            }
            #expect(checked.items.last?.title.contains(expected) == true)
            #expect(!String(describing: checked).contains(secret))
            #expect(checked.hasError == (code != 200))
        }
        #expect(calls == 4)
        // 지정한 호스트가 아니면 토큰을 싣지 않는다(설정 파일의 URL은 신뢰하지 않는다).
        for host in ["other.example.com", nil] as [String?] {
            _ = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: host) { _, token in
                #expect(token == nil)
                return 401
            }
        }
        let unreachable = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: "example.com") { _, _ in
            throw NSError(domain: secret, code: 1)
        }
        #expect(unreachable.items.last?.title.contains("unreachable") == true)
        #expect(!String(describing: unreachable).contains(secret))
        for (endpoint, token) in [("https://localhost/artifactory/api/swift/key", secret), (url, "bad\n" + secret)] {
            let blocked = await RegistryDoctor.checkConnections(report: .init(items: [], jfrogURLs: [endpoint]), enabled: true, token: token, tokenHost: "example.com") { _, _ in
                Issue.record("차단된 요청이 실행됨")
                return 200
            }
            #expect(blocked.items.last?.title.contains("blocked") == true)
            #expect(!String(describing: blocked).contains(secret))
        }
    }
}
