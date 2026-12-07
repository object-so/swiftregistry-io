import Crypto
import Foundation
@testable import RegistryCore
import XCTest

final class BuildProvenanceTests: XCTestCase {
    private let type = "application/vnd.in-toto+json"
    private let archive = String(repeating: "a", count: 64)
    private let builder = "https://builder.example.test/releases"
    private let buildType = "https://builder.example.test/swift/v1"
    private let source = "git+https://github.com/example/swift@refs/tags/v1.0.0"
    private let commit = String(repeating: "b", count: 40)

    func testAuthenticatesExactBytesAndSupportsStandardAndURLSafeEnvelopeEncoding() throws {
        let key = P256.Signing.PrivateKey()
        let verifier = try makeVerifier(key)
        let payload = try statement()
        for urlSafe in [false, true] {
            let envelope = try sign(payload, using: key, urlSafe: urlSafe)
            let verified = try verifier.verify(envelope, archiveSHA256: archive)
            XCTAssertEqual(verified.archiveSHA256, archive)
            XCTAssertEqual(verified.builderID, builder)
            XCTAssertEqual(verified.documentSHA256, SourceArchiveChecksum.sha256Hex(Array(envelope)))
        }
        let altered = try sign(payload, using: key, transmitted: payload + Data(" ".utf8))
        assertRejected(.invalidSignature, altered, verifier: verifier)
        let untrusted = try sign(payload, using: P256.Signing.PrivateKey())
        assertRejected(.invalidSignature, untrusted, verifier: verifier)
    }

    func testRejectsSameFilenameWithDifferentArchiveOrDifferentBuildInputs() throws {
        let key = P256.Signing.PrivateKey()
        let verifier = try makeVerifier(key)
        let wrongDigest = try sign(statement(archive: String(repeating: "c", count: 64)), using: key)
        assertRejected(.subjectMismatch, wrongDigest, verifier: verifier)
        for payload in [
            try statement(builder: "https://builder.example.test/unapproved"),
            try statement(buildType: "https://builder.example.test/other"),
            try statement(source: "git+https://github.com/another/swift@refs/tags/v1.0.0"),
            try statement(commit: String(repeating: "e", count: 40)),
            try statement(duplicateSource: true),
            try statement(extraBuildParameter: true),
        ] {
            assertRejected(.buildMismatch, try sign(payload, using: key), verifier: verifier)
        }
    }

    func testRejectsOversizedEnvelopeAndUnsupportedStatements() throws {
        let key = P256.Signing.PrivateKey()
        let verifier = try makeVerifier(key)
        assertRejected(.oversized, Data(repeating: 0, count: BuildProvenance.maximumEnvelopeBytes + 1), verifier: verifier)
        assertRejected(.invalidEnvelope, try sign(statement(), using: key, payloadType: "application/json"), verifier: verifier)
        assertRejected(.invalidStatement,
            try sign(statement(predicate: "https://slsa.dev/provenance/v0.2"), using: key), verifier: verifier)
        assertRejected(.invalidStatement, try sign(Data("[]".utf8), using: key), verifier: verifier)
        let payloadWithDuplicateField = Data("{\"_type\":\"ignored\",".utf8) + (try statement()).dropFirst()
        assertRejected(.invalidStatement, try sign(payloadWithDuplicateField, using: key), verifier: verifier)
        let envelopeWithDuplicateField = Data("{\"payloadType\":\"ignored\",".utf8) + (try sign(statement(), using: key)).dropFirst()
        assertRejected(.invalidEnvelope, envelopeWithDuplicateField, verifier: verifier)
    }

    private func makeVerifier(_ key: P256.Signing.PrivateKey) throws -> BuildProvenance {
        try BuildProvenance(publicKey: key.publicKey.x963Representation, builderID: builder, buildType: buildType,
                            sourceURI: source, sourceCommit: commit, externalParameters: ["archive": .string("archive.zip")])
    }

    private func statement(archive: String? = nil, builder: String? = nil, buildType: String? = nil, source: String? = nil,
                           commit: String? = nil, duplicateSource: Bool = false, extraBuildParameter: Bool = false,
                           predicate: String = "https://slsa.dev/provenance/v1") throws -> Data {
        let dependency: [String: Any] = ["uri": source ?? self.source, "digest": ["gitCommit": commit ?? self.commit]]
        var dependencies: [[String: Any]] = [dependency, ["uri": "https://dependency.example.test/base"]]
        if duplicateSource { dependencies.append(dependency) }
        var parameters = ["archive": "archive.zip"]
        if extraBuildParameter { parameters["ref"] = "refs/heads/other" }
        return try JSONSerialization.data(withJSONObject: [
            "_type": "https://in-toto.io/Statement/v1",
            "predicateType": predicate,
            "subject": [["name": "archive.zip", "digest": ["sha256": archive ?? self.archive]]],
            "predicate": [
                "runDetails": ["builder": ["id": builder ?? self.builder]],
                "buildDefinition": ["buildType": buildType ?? self.buildType, "externalParameters": parameters, "resolvedDependencies": dependencies],
            ],
        ], options: .sortedKeys)
    }

    private func sign(_ payload: Data, using key: P256.Signing.PrivateKey, transmitted: Data? = nil,
                      payloadType: String? = nil, urlSafe: Bool = false) throws -> Data {
        let payloadType = payloadType ?? type
        let bytes = Data("DSSEv1 \(payloadType.utf8.count) \(payloadType) \(payload.count) ".utf8) + payload
        let signature = try key.signature(for: bytes)
        func encode(_ bytes: Data) -> String {
            let base64 = bytes.base64EncodedString()
            return urlSafe ? base64.replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") : base64
        }

        return try JSONSerialization.data(withJSONObject: [
            "payloadType": payloadType,
            "payload": encode(transmitted ?? payload),
            "signatures": [["keyid": "unauthenticated-hint", "sig": encode(signature.rawRepresentation)]],
        ])
    }

    private func assertRejected(_ failure: BuildProvenance.Failure, _ envelope: Data, verifier: BuildProvenance,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try verifier.verify(envelope, archiveSHA256: archive), file: file, line: line) {
            XCTAssertEqual($0 as? BuildProvenance.Failure, failure, file: file, line: line)
        }
    }
}
