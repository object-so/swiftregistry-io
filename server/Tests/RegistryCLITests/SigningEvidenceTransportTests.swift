import AsyncHTTPClient
import Foundation
import NIOSSL
import Vapor
import XCTest
@testable import RegistryCLI

final class SigningEvidenceTransportTests: XCTestCase {
    func testHTTPSResponseIsReadAndRedirectIsRejected() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        let certificate = directory.appendingPathComponent("fixture.crt")
        let key = directory.appendingPathComponent("fixture.key")
        let openssl = Process()
        openssl.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        openssl.arguments = ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
            "-addext", "extendedKeyUsage=serverAuth", "-out", certificate.path, "-keyout", key.path]
        openssl.standardOutput = FileHandle.nullDevice
        openssl.standardError = FileHandle.nullDevice
        try openssl.run()
        openssl.waitUntilExit()
        guard openssl.terminationStatus == 0 else {
            throw NSError(domain: "SigningEvidenceTransportTests.certificate", code: Int(openssl.terminationStatus))
        }

        let app = try await Application.make(.testing)
        do {
            let chain = try NIOSSLCertificate.fromPEMFile(certificate.path)
            app.http.server.configuration.tlsConfiguration = .makeServerConfiguration(
                certificateChain: chain.map { .certificate($0) },
                privateKey: .privateKey(try NIOSSLPrivateKey(file: key.path, format: .pem)))
            let token = "fixture-read-token"
            app.get("acme", "library", "1.2.3") { req -> Response in
                guard req.query[String.self, at: "include"] == "supply-chain",
                      req.headers.bearerAuthorization?.token == token,
                      req.headers.first(name: .accept) == "application/vnd.swift.registry.v1+json" else {
                    throw Abort(.unauthorized)
                }
                let body = #"{"id":"acme.library","version":"1.2.3","resources":[],"supplyChain":{"provenanceVerified":true,"sbomLinked":true}}"#
                return Response(status: .ok, headers: ["Content-Type": "application/vnd.swift.registry.v1+json", "Content-Version": "1"],
                    body: .init(string: body))
            }
            app.get("acme", "redirect", "1.2.3") { _ in
                Response(status: .temporaryRedirect, headers: ["Location": "/acme/library/1.2.3?include=supply-chain"])
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let base = "https://127.0.0.1:\(port)"
            var tls = TLSConfiguration.makeClientConfiguration()
            tls.trustRoots = .certificates(chain)
            var configuration = HTTPClient.Configuration()
            configuration.tlsConfiguration = tls
            let environment = ["SWIFTREGISTRY_TOKEN": token, "REGISTRY_BASE_URL": base]
            let send: (URL, String?) async throws -> Data = {
                try await SigningEvidence.fetch($0, token: $1, configuration: configuration)
            }

            let read = try SigningEvidence.parse(["acme.library", "1.2.3", "--json"])
            var output = ""
            try await read.execute(environment: environment, send: send, output: { output = $0 })
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            let evidence = try XCTUnwrap(report["supplyChain"] as? [String: Any])
            XCTAssertEqual(evidence["provenanceVerified"] as? Bool, true)
            XCTAssertEqual(evidence["sbomLinked"] as? Bool, true)
            XCTAssertFalse(output.contains(token))

            let redirect = try SigningEvidence.parse(["acme.redirect", "1.2.3", "--json"])
            do {
                try await redirect.execute(environment: environment, send: send, output: { _ in XCTFail("A redirect must not produce output") })
                XCTFail("Expected rejection of the redirect")
            } catch {
                XCTAssertTrue(String(describing: error).contains("HTTP 307"))
            }
            await app.server.shutdown()
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            try? await app.asyncShutdown()
            throw error
        }
    }
}
