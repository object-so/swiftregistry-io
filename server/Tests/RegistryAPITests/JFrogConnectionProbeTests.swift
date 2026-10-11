import XCTest
@testable import RegistryAPI

final class JFrogConnectionProbeTests: XCTestCase {
    func testStatusAndAuthenticationBranches() async {
        for code: UInt in [200, 204, 401, 403, 302, 500] {
            let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { url, host, address, token, _ in
                XCTAssertEqual(url, "https://acme.jfrog.io/swift")
                XCTAssertEqual(host, "acme.jfrog.io")
                XCTAssertEqual(address, "8.8.8.8")
                // 2xx 뒤에는 같은 요청을 토큰 없이 한 번 더 보낸다 — 이 엔드포인트는 익명을 거부한다.
                guard let token else { return 401 }
                XCTAssertEqual(token, "one-shot")
                return code
            })
            let result = await probe.probe(baseURL: "https://acme.jfrog.io/swift", token: "one-shot")
            XCTAssertTrue(result.reachable)
            XCTAssertEqual(result.status, code < 300 ? .ok : (code == 401 || code == 403 ? .unauthorized : .unexpected))
            XCTAssertEqual(result.authenticated, code < 300 ? true : (code == 401 || code == 403 ? false : nil))
        }
        let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, token, _ in
            XCTAssertNil(token); return 200
        })
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
        XCTAssertNil(result.authenticated)
    }

    func testAuthenticationIsNotClaimedWhenAnonymousAlsoSucceeds() async {
        // 익명 접근을 허용하거나 Authorization 을 무시하는 엔드포인트: 어떤 토큰에도 2xx 다.
        let open = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, _, _ in 200 })
        let result = await open.probe(baseURL: "https://acme.jfrog.io", token: "wrong-token")
        XCTAssertEqual(result.status, .ok)
        XCTAssertNil(result.authenticated, "익명으로도 통하면 토큰이 통했다고 말하지 않는다")
        // 익명 재확인 자체가 실패해도 성공으로 단정하지 않는다.
        enum Failure: Error { case test }
        let flaky = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, token, _ in
            if token == nil { throw Failure.test }
            return 200
        })
        let unknown = await flaky.probe(baseURL: "https://acme.jfrog.io", token: "t")
        XCTAssertEqual(unknown.status, .ok)
        XCTAssertNil(unknown.authenticated)
    }

    func testFallsBackToNextValidatedAddress() async {
        enum Failure: Error { case test }
        let tried = Tried()
        let probe = JFrogConnectionProbe(resolve: { _, _ in ["2606:4700:4700::1111", "8.8.8.8"] }, request: { _, _, address, _, _ in
            await tried.add(address)
            if address == "8.8.8.8" { return 204 }
            throw Failure.test
        })
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
        XCTAssertEqual(result.status, .ok)
        let addresses = await tried.values
        XCTAssertEqual(addresses, ["2606:4700:4700::1111", "8.8.8.8"])
    }

    private actor Tried {
        var values: [String] = []
        func add(_ value: String) { values.append(value) }
    }

    func testPublicIPv6LiteralPinsUnbracketedAddress() async {
        let probe = JFrogConnectionProbe(resolve: { host, _ in
            XCTAssertEqual(host, "2606:4700:4700::1111")
            return [host]
        }, request: { _, host, address, _, _ in
            XCTAssertEqual(host, "2606:4700:4700::1111")
            XCTAssertEqual(address, host)
            return 200
        })
        let result = await probe.probe(baseURL: "https://[2606:4700:4700::1111]/swift", token: nil)
        XCTAssertEqual(result.status, .ok)
    }

    func testAnyPrivateOrReservedAddressBlocksBeforeHTTP() async {
        for address in ["127.0.0.1", "10.0.0.1", "169.254.169.254", "192.168.1.1", "0.0.0.0", "224.0.0.1", "::1", "fc00::1", "fe80::1", "::ffff:10.0.0.1", "some-host",
                        "192.0.2.10", "198.51.100.7", "203.0.113.9", "192.88.99.1", "198.18.0.1", "100.64.0.1",
                        "2001:db8::1", "3fff::1", "2001::1", "2001:2::1", "100::1"] {
            let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8", address] }, request: { _, _, _, _, _ in
                XCTFail("blocked addresses must never reach transport"); return 200
            })
            let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: "secret")
            XCTAssertEqual(result.status, .blocked, address)
            XCTAssertFalse(result.reachable)
        }
    }

    func testRevalidatesSavedURLAndRejectsHeaderInjection() async {
        let probe = JFrogConnectionProbe(resolve: { _, _ in XCTFail("invalid input must not resolve"); return [] }, request: { _, _, _, _, _ in
            XCTFail("invalid input must not connect"); return 200
        })
        for url in ["http://acme.jfrog.io", "https://127.0.0.1", "https://user:secret@acme.jfrog.io", "https://acme.jfrog.io?token=secret"] {
            let result = await probe.probe(baseURL: url, token: nil)
            XCTAssertEqual(result.status, .blocked)
        }
        let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: "secret\r\nX-Injected: yes")
        XCTAssertEqual(result.status, .blocked)
    }

    func testUnreachableFromDNSOrTransportOrEmptyAnswer() async {
        enum Failure: Error { case test }
        let probes = [
            JFrogConnectionProbe(resolve: { _, _ in throw Failure.test }, request: { _, _, _, _, _ in XCTFail(); return 200 }),
            JFrogConnectionProbe(resolve: { _, _ in [] }, request: { _, _, _, _, _ in XCTFail(); return 200 }),
            JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { _, _, _, _, _ in throw Failure.test }),
        ]
        for probe in probes {
            let result = await probe.probe(baseURL: "https://acme.jfrog.io", token: nil)
            XCTAssertEqual(result.status, .unreachable)
        }
    }
}
