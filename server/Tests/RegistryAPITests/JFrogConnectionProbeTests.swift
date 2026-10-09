import XCTest
@testable import RegistryAPI

final class JFrogConnectionProbeTests: XCTestCase {
    func testStatusAndAuthenticationBranches() async {
        for code: UInt in [200, 204, 401, 403, 302, 500] {
            let probe = JFrogConnectionProbe(resolve: { _, _ in ["8.8.8.8"] }, request: { url, host, address, token, _ in
                XCTAssertEqual(url, "https://acme.jfrog.io/swift")
                XCTAssertEqual(host, "acme.jfrog.io")
                XCTAssertEqual(address, "8.8.8.8")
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
        for address in ["127.0.0.1", "10.0.0.1", "169.254.169.254", "192.168.1.1", "0.0.0.0", "224.0.0.1", "::1", "fc00::1", "fe80::1", "::ffff:10.0.0.1", "some-host"] {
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
