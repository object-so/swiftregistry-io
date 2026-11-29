import XCTest
import AsyncHTTPClient
import NIOSSL
@testable import RegistryAPI
#if os(Linux)
import Glibc
#else
import Darwin
#endif

final class JFrogProxyTLSIntegrationTests: XCTestCase {
    func testConnectTunnelPinsAddressAndValidatesTLS() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("registry-proxy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let fixture = Process()
        var launched = false
        defer {
            if fixture.isRunning {
                fixture.terminate()
                let deadline = Date().addingTimeInterval(2)
                while fixture.isRunning, Date() < deadline { usleep(10_000) }
                if fixture.isRunning { kill(fixture.processIdentifier, SIGKILL) }
            }
            if launched { fixture.waitUntilExit() }
            try? FileManager.default.removeItem(at: root)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        fixture.arguments = ["python3", "-c", Self.fixture, root.path]
        fixture.environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        fixture.standardOutput = FileHandle.nullDevice
        fixture.standardError = FileHandle.nullDevice
        try fixture.run()
        launched = true
        let ready = root.appendingPathComponent("ready")
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: ready.path), fixture.isRunning, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let port = try String(contentsOf: ready, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        var configuration = try JFrogConnectionProbe.connectionConfiguration(
            host: "fixture.example", address: "8.8.8.8", proxyURL: "http://127.0.0.1:" + port
        )
        var tls = TLSConfiguration.makeClientConfiguration()
        tls.trustRoots = .certificates(try NIOSSLCertificate.fromPEMFile(root.appendingPathComponent("cert.pem").path))
        configuration.tlsConfiguration = tls
        let client = HTTPClient(configuration: configuration)
        do {
            var request = HTTPClientRequest(url: "https://fixture.example/probe")
            request.method = .HEAD
            let response = try await client.execute(request, timeout: .seconds(3))
            XCTAssertEqual(response.status.code, 204)
            let redirect = try await client.execute(HTTPClientRequest(url: "https://fixture.example/redirect"), timeout: .seconds(3))
            XCTAssertEqual(redirect.status.code, 302)
            try await client.shutdown()
        } catch {
            try? await client.shutdown()
            throw error
        }
        // Same trusted certificate, wrong hostname: a tunnel must not disable hostname verification.
        configuration.dnsOverride = ["wrong.example": "8.8.8.8"]
        // Preserve the first TLS error rather than retrying until the bounded fixture closes.
        configuration.connectionPool.retryConnectionEstablishment = false
        let invalid = HTTPClient(configuration: configuration)
        do {
            _ = try await invalid.execute(HTTPClientRequest(url: "https://wrong.example/probe"), timeout: .seconds(3))
            XCTFail("Proxy accepted a certificate for a different hostname")
        } catch {
            XCTAssertEqual(error as? NIOSSLExtraError, .failedToValidateHostname, String(reflecting: error))
        }
        try await invalid.shutdown()
        let evidence = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
        XCTAssertTrue(evidence.contains("CONNECT 8.8.8.8:443 HTTP/1.1"))
        XCTAssertFalse(evidence.contains("CONNECT fixture.example"))
        XCTAssertTrue(evidence.contains("SNI fixture.example"))
        XCTAssertTrue(evidence.contains("SNI wrong.example"))
        XCTAssertTrue(evidence.contains("HEAD /probe HTTP/1.1"))
        XCTAssertFalse(evidence.contains(" /followed "))
    }

    private static let fixture = #"""
import pathlib, select, signal, socket, ssl, subprocess, sys, threading, time
root = pathlib.Path(sys.argv[1])
subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
    '-keyout', str(root/'key.pem'), '-out', str(root/'cert.pem'), '-days', '1',
    '-subj', '/CN=fixture.example', '-addext', 'subjectAltName=DNS:fixture.example'],
    check=True, timeout=5, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
(root/'key.pem').chmod(0o600)
lock = threading.Lock()
def event(value):
    with lock:
        with (root/'events').open('a') as output: output.write(value + '\n')
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(str(root/'cert.pem'), str(root/'key.pem'))
context.set_servername_callback(lambda sock, name, ctx: event('SNI ' + str(name)))
def listener():
    sock = socket.socket()
    sock.bind(('127.0.0.1', 0)); sock.listen(); sock.settimeout(0.2)
    return sock
upstream, proxy = listener(), listener()
stop = threading.Event()
signal.signal(signal.SIGTERM, lambda *_: stop.set())
def header(sock):
    data = b''
    while b'\r\n\r\n' not in data:
        part = sock.recv(1024)
        if not part or len(data) + len(part) > 8192: raise ValueError('header')
        data += part
    return data.split(b'\r\n', 1)[0].decode('ascii')
def https(sock):
    with sock:
        sock.settimeout(3)
        try:
            with context.wrap_socket(sock, server_side=True) as tls:
                line = header(tls); event(line)
                reply = b'302 Found\r\nLocation: https://fixture.example/followed' if ' /redirect ' in line else b'204 No Content'
                tls.sendall(b'HTTP/1.1 ' + reply + b'\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
        except (OSError, ValueError): pass
def tunnel(sock):
    with sock:
        sock.settimeout(3)
        try:
            line = header(sock); event(line)
            if line != 'CONNECT 8.8.8.8:443 HTTP/1.1':
                sock.sendall(b'HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n'); return
            # Only this validated virtual destination maps to our owned TLS listener; never connect outward.
            with socket.create_connection(upstream.getsockname(), timeout=3) as target:
                sock.sendall(b'HTTP/1.1 200 Connection Established\r\n\r\n')
                end = time.monotonic() + 4
                while not stop.is_set() and time.monotonic() < end:
                    for source in select.select([sock, target], [], [], 0.1)[0]:
                        data = source.recv(16384)
                        if not data: return
                        (target if source is sock else sock).sendall(data)
        except (OSError, ValueError): pass
threads = []
try:
    ready_tmp = root/'ready.tmp'
    ready_tmp.write_text(str(proxy.getsockname()[1]))
    ready_tmp.replace(root/'ready')
    end = time.monotonic() + 30
    while not stop.is_set() and time.monotonic() < end and len(threads) < 12:
        for source in select.select([upstream, proxy], [], [], 0.1)[0]:
            connection, _ = source.accept()
            worker = threading.Thread(target=https if source is upstream else tunnel, args=(connection,))
            threads.append(worker); worker.start()
finally:
    stop.set(); upstream.close(); proxy.close()
    for worker in threads: worker.join(timeout=5)
"""#
}
