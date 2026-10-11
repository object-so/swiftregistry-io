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
        // 출력에는 스킴과 호스트만 나간다 — 경로에는 자격증명이 실릴 수 있다(기존 진단이 가리는 것을 다시 드러내지 않는다).
        let native = RegistryBackend.identify("https://registry.example.com/t0ken-in-path/registry")
        #expect(native.kind == .native)
        #expect(native.description == "네이티브 Swift Registry — https://registry.example.com")
        let prefixed = RegistryBackend.identify("https://example.com/t0ken-in-path/artifactory/api/swift/swift-virtual")
        #expect(prefixed.kind == .jfrog)
        #expect(!prefixed.description.contains("t0ken-in-path"))
        // 저장소 키도 경로의 일부다 — 출력하지 않고, 접미사에서 추정한 레이아웃 낱말만 보여 준다.
        #expect(prefixed.description == "JFrog — https://example.com — 레이아웃: virtual(이름으로 추정)")
        let keyAsSecret = RegistryBackend.identify("https://example.com/artifactory/api/swift/s3cr3t-t0ken-value")
        #expect(keyAsSecret.kind == .jfrog)
        #expect(!keyAsSecret.description.contains("s3cr3t"))
    }

    @Test func optInAndStatuses() async {
        let url = "https://example.com/artifactory/api/swift/key"
        let report = DiagnosticReport(items: [], jfrogURLs: [url])
        let secret = "doctor-secret-never-output"
        var calls = 0
        func classify(_ code: Int?, _ token: String?) -> JFrogAuthResult {
            JFrogAuthResult.classify(statusCode: code, hasToken: token != nil)
        }
        let skipped = await RegistryDoctor.checkConnections(report: report, enabled: false, token: secret, tokenHost: "example.com") { _, token in
            calls += 1
            return classify(200, token)
        }
        #expect(calls == 0)
        #expect(skipped == report)
        // 토큰을 실은 점검: 2xx 는 경고(토큰의 유효성 미확인), 401·403·그 밖은 오류.
        for (code, expected, severity) in [(200, "ok", DiagnosticSeverity.warning), (401, "unauthorized", .error),
                                           (403, "forbidden", .error), (302, "unexpected", .error)] {
            let checked = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: "example.com") { endpoint, token in
                #expect(endpoint == url)
                #expect(token == secret)
                calls += 1
                return classify(code, token)
            }
            #expect(checked.items.last?.title.contains(expected) == true)
            #expect(checked.items.last?.severity == severity)
            #expect(!String(describing: checked).contains(secret))
            #expect(checked.hasError == (severity == .error))
        }
        #expect(calls == 4)
        // 점검이 토큰의 유효성까지 확인해 준 경우에만 정상이다.
        let verified = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: "example.com") { _, _ in
            JFrogAuthResult(status: .ok, authenticated: true)
        }
        #expect(verified.items.last?.severity == .ok)
        // 지정한 호스트가 아니면 토큰을 싣지 않는다(설정 파일의 URL은 신뢰하지 않는다). 토큰 없는 점검에서 401 은
        // «도달 가능»이므로 오류가 아니다.
        for host in ["other.example.com", nil] as [String?] {
            let anonymous = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: host) { _, token in
                #expect(token == nil)
                return classify(401, token)
            }
            // 요청 자체는 토큰 없이 나가고 «도달 가능»으로 판정되지만, 준 토큰이 어디에도 실리지 않았으므로 전체는 오류다 —
            // 호스트를 잘못 적은 채 성공으로 끝나지 않는다.
            #expect(anonymous.items.last?.severity == .ok)
            #expect(anonymous.hasError)
            #expect(anonymous.items.contains { $0.severity == .error && $0.title.contains("토큰을 보낼 레지스트리가 없습니다") })
            #expect(!String(describing: anonymous).contains(secret))
        }
        // 토큰을 주지 않은 점검에서는 그 오류가 없다.
        let tokenless = await RegistryDoctor.checkConnections(report: report, enabled: true, token: nil, tokenHost: nil) { _, token in
            classify(401, token)
        }
        #expect(!tokenless.hasError)
        let unreachable = await RegistryDoctor.checkConnections(report: report, enabled: true, token: secret, tokenHost: "example.com") { _, token in
            classify(nil, token)
        }
        #expect(unreachable.items.last?.title.contains("unreachable") == true)
        #expect(unreachable.hasError)
        #expect(!String(describing: unreachable).contains(secret))
        for (endpoint, token) in [("https://localhost/artifactory/api/swift/key", secret), (url, "bad\n" + secret)] {
            let blocked = await RegistryDoctor.checkConnections(report: .init(items: [], jfrogURLs: [endpoint]), enabled: true, token: token, tokenHost: "example.com") { _, _ in
                Issue.record("차단된 요청이 실행됨")
                return JFrogAuthResult(status: .ok, authenticated: nil)
            }
            #expect(blocked.items.last?.title.contains("blocked") == true)
            #expect(blocked.hasError)
            #expect(!String(describing: blocked).contains(secret))
        }
    }

    @Test("토큰 동의는 호스트와 포트에 묶인다 — 같은 이름의 다른 포트로는 토큰을 보내지 않는다")
    func tokenBoundToHostAndPort() async {
        let standard = "https://packages.example.com/artifactory/api/swift/a"
        let alternate = "https://packages.example.com:8443/artifactory/api/swift/b"
        let report = DiagnosticReport(items: [], jfrogURLs: [standard, alternate])
        func tokenized(_ tokenHost: String) async -> (urls: Set<String>, error: Bool) {
            let sent = Sent()
            let checked = await RegistryDoctor.checkConnections(report: report, enabled: true, token: "tok", tokenHost: tokenHost) { url, token in
                if token != nil { await sent.add(url) }
                return JFrogAuthResult(status: .ok, authenticated: true)
            }
            return (await sent.urls, checked.items.contains { $0.title.contains("토큰을 보낼 레지스트리가 없습니다") })
        }
        #expect(await tokenized("packages.example.com").urls == [standard])
        #expect(await tokenized("Packages.Example.com:443").urls == [standard])
        #expect(await tokenized("packages.example.com:8443").urls == [alternate])
        let wrongPort = await tokenized("packages.example.com:9000")
        #expect(wrongPort.urls.isEmpty && wrongPort.error)
        let withPath = await tokenized("packages.example.com/artifactory")
        #expect(withPath.urls.isEmpty && withPath.error)
    }

    @Test("JFrog 레지스트리가 하나도 없는데 토큰을 주면 오류다 — 토큰이 시험되지 않은 채 성공으로 끝나지 않는다")
    func tokenWithoutJFrogTargetIsError() async {
        let checked = await RegistryDoctor.checkConnections(report: .init(items: [], jfrogURLs: []), enabled: true, token: "tok",
                                                             tokenHost: "packages.example.com") { _, _ in JFrogAuthResult(status: .ok, authenticated: true) }
        #expect(checked.hasError)
        let tokenless = await RegistryDoctor.checkConnections(report: .init(items: [], jfrogURLs: []), enabled: true, token: nil,
                                                               tokenHost: nil) { _, _ in JFrogAuthResult(status: .ok, authenticated: true) }
        #expect(!tokenless.hasError)
    }

    private actor Sent {
        var urls: Set<String> = []
        func add(_ url: String) { urls.insert(url) }
    }
}
