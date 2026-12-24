import Testing
@testable import RegistryAPI

struct JFrogConnectionProbeTests {
    @Test
    func noOutboundBlocksBeforeDNSAndHTTP() async {
        let calls = Tried()
        let probe = JFrogConnectionProbe(resolve: { _, _ in
            await calls.add("dns")
            return ["8.8.8.8"]
        }, request: { _, _, _, _, _ in
            await calls.add("http")
            return 200
        }, noOutbound: true)
        let result = await probe.probe(baseURL: "https://packages.example.com", token: "fixture-token")
        #expect(result.status == .blocked)
        let attempted = await calls.values
        #expect(attempted == [])
    }

    @Test
    func statusAndAuthenticationBranches() async {
        for code: UInt in [200, 204, 401, 403, 302, 500] {
            let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { url, host, address, token, _ in
                #expect(url == "https://acme.jfrog.io/swift")
                #expect(host == "acme.jfrog.io")
                #expect(address == "8.8.8.8")
                #expect(token == "one-shot")
                return code
            })
            let result = await probe.probe(baseURL: "https://acme.jfrog.io/swift", token: "one-shot")
            #expect(result.reachable)
            let expectedStatus: JFrogProbeResult.Status = code < 300 ? .ok : (code == 401 ? .unauthorized : (code == 403 ? .forbidden : .unexpected))
            #expect(result.status == expectedStatus)
            // 인증 실패를 확정하는 것은 401 뿐이다. 403 은 올바른 토큰의 권한 부족일 수 있다.
            let expectedAuthenticated: Bool? = code == 401 ? false : nil
            #expect(result.authenticated == expectedAuthenticated)
        }
        let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, token, _ in
            #expect(token == nil); return 200
        })
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
        #expect(result.authenticated == nil)
    }

    @Test
    func successNeverClaimsAuthentication() async {
        // 2xx 는 토큰이 통했다는 증거가 아니다(익명 허용·헤더 무시·아무 Bearer 나 받는 게이트웨이). 거부만 확정한다.
        let calls = Tried()
        let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, address, _, _ in
            await calls.add(address); return 200
        })
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: "any-token")
        #expect(result.status == .ok)
        #expect(result.authenticated == nil)
        let count = await calls.values.count
        #expect(count == 1, "토큰을 추가 요청으로 다시 내보내지 않는다")
    }

    @Test
    func fallsBackToNextValidatedAddress() async {
        enum Failure: Error { case test }
        let tried = Tried()
        let probe = JFrogConnectionProbe(resolve: { _, _ in ["2606:4700:4700::1111", "8.8.8.8"] }, request: { _, _, address, _, _ in
            await tried.add(address)
            if address == "8.8.8.8" { return 204 }
            throw Failure.test
        })
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
        #expect(result.status == .ok)
        let addresses = await tried.values
        #expect(addresses == ["2606:4700:4700::1111", "8.8.8.8"])
    }

    private actor Tried {
        var values: [String] = []
        func add(_ value: String) { values.append(value) }
    }

    @Test
    func publicIPv6LiteralPinsUnbracketedAddress() async {
        let probe = JFrogConnectionProbe(resolve: { host, _ in
            #expect(host == "2606:4700:4700::1111")
            return [host]
        }, request: { _, host, address, _, _ in
            #expect(host == "2606:4700:4700::1111")
            #expect(address == host)
            return 200
        })
        let result = await probe.probe(baseURL: "https://[2606:4700:4700::1111]/swift", token: nil)
        #expect(result.status == .ok)
    }

    @Test
    func anyPrivateOrReservedAddressBlocksBeforeHTTP() async {
        for address in ["127.0.0.1", "10.0.0.1", "169.254.169.254", "192.168.1.1", "0.0.0.0", "224.0.0.1", "::1", "fc00::1", "fe80::1", "::ffff:10.0.0.1", "some-host",
                        "192.0.0.5", "192.0.2.10", "198.51.100.7", "203.0.113.9", "192.88.99.1", "198.18.0.1", "100.64.0.1",
                        "2001:db8::1", "3fff::1", "2001::1", "2001:2::1", "100::1", "4000::1", "5f00::1", "8000::1"] {
            let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8", address] }, request: { _, _, _, _, _ in
                Issue.record("blocked addresses must never reach transport"); return 200
            })
            let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: "secret")
            #expect(result.status == .blocked, "\(address)")
            #expect(!result.reachable)
        }
    }

    @Test
    func revalidatesSavedURLAndRejectsHeaderInjection() async {
        let probe = JFrogConnectionProbe(resolve: { _, _ in Issue.record("invalid input must not resolve"); return [] }, request: { _, _, _, _, _ in
            Issue.record("invalid input must not connect"); return 200
        })
        for url in ["http://acme.jfrog.io", "https://127.0.0.1", "https://user:secret@acme.jfrog.io", "https://acme.jfrog.io?token=secret"] {
            let result = await probe.probe(baseURL: url, token: nil)
            #expect(result.status == .blocked)
        }
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: "secret\r\nX-Injected: yes")
        #expect(result.status == .blocked)
    }

    @Test
    func unreachableFromDNSOrTransportOrEmptyAnswer() async {
        enum Failure: Error { case test }
        let probes = [
            JFrogConnectionProbe(resolve: { _, _ in throw Failure.test }, request: { _, _, _, _, _ in Issue.record(); return 200 }),
            JFrogConnectionProbe(resolve: { _, _ in [] }, request: { _, _, _, _, _ in Issue.record(); return 200 }),
            JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, _, _ in throw Failure.test }),
        ]
        for probe in probes {
            let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
            #expect(result.status == .unreachable)
        }
    }
}
