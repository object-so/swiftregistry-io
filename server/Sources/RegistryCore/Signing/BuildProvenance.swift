import Crypto
import Foundation

/// The verifier receives the producer key and build expectations from trusted registry configuration.
public struct BuildProvenance: Sendable {
    public static let maximumEnvelopeBytes = 1_048_576
    private static let payloadType = "application/vnd.in-toto+json"
    private static let predicateType = "https://slsa.dev/provenance/v1"
    private static let statementType = "https://in-toto.io/Statement/v1"

    public enum Failure: Error, Equatable {
        case invalidTrust, oversized, invalidEnvelope, invalidSignature, invalidStatement, subjectMismatch, buildMismatch
    }

    public struct Verified: Sendable, Equatable {
        public let documentSHA256: String
        public let archiveSHA256: String
        public let builderID: String
        public let sbomSHA256: String?
    }

    private let key: P256.Signing.PublicKey
    private let builderID: String
    private let buildType: String
    private let sourceURI: String
    private let sourceCommit: String
    private let externalParameters: [String: JSONValue]

    public init(publicKey: Data, builderID: String, buildType: String, sourceURI: String, sourceCommit: String,
                externalParameters: [String: JSONValue]) throws {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              [builderID, buildType, sourceURI].allSatisfy({ (1...1024).contains($0.utf8.count) }),
              [40, 64].contains(sourceCommit.utf8.count), Self.isLowercaseHex(sourceCommit)
        else { throw Failure.invalidTrust }
        self.key = key
        self.builderID = builderID
        self.buildType = buildType
        self.sourceURI = sourceURI
        self.sourceCommit = sourceCommit
        self.externalParameters = externalParameters
    }

    public func verify(_ document: Data, archiveSHA256: String) throws -> Verified {
        guard document.count <= Self.maximumEnvelopeBytes else { throw Failure.oversized }
        guard let envelope = try? JSONValue.parse(document, rejectDuplicateKeys: true),
              let payloadType = envelope["payloadType"]?.stringValue, payloadType == Self.payloadType,
              let signatures = envelope["signatures"]?.arrayValue, (1...16).contains(signatures.count),
              let encoded = envelope["payload"]?.stringValue, let payload = Self.decodeBase64(encoded), !payload.isEmpty
        else { throw Failure.invalidEnvelope }

        let type = Data(payloadType.utf8)
        var authenticated = Data("DSSEv1 \(type.count) ".utf8)
        authenticated.append(type)
        authenticated.append(contentsOf: " \(payload.count) ".utf8)
        authenticated.append(payload)
        guard signatures.contains(where: { candidate in
            guard let encoded = candidate["sig"]?.stringValue, encoded.utf8.count <= 100,
                  let bytes = Self.decodeBase64(encoded),
                  let signature = try? P256.Signing.ECDSASignature(rawRepresentation: bytes) else { return false }
            return key.isValidSignature(signature, for: authenticated)
        }) else { throw Failure.invalidSignature }

        guard let statement = try? JSONValue.parse(payload, rejectDuplicateKeys: true),
              statement["_type"]?.stringValue == Self.statementType,
              statement["predicateType"]?.stringValue == Self.predicateType,
              let subjects = statement["subject"]?.arrayValue, (1...128).contains(subjects.count),
              subjects.allSatisfy({ $0["digest"]?.objectValue?.isEmpty == false }),
              let definition = statement["predicate"]?["buildDefinition"],
              let dependencies = definition["resolvedDependencies"]?.arrayValue, (1...256).contains(dependencies.count)
        else { throw Failure.invalidStatement }
        guard archiveSHA256.utf8.count == 64, Self.isLowercaseHex(archiveSHA256),
              subjects.contains(where: {
                  $0["name"]?.stringValue != "sbom.cdx.json" && $0["digest"]?["sha256"]?.stringValue == archiveSHA256
              })
        else { throw Failure.subjectMismatch }

        let sourceRevisions = dependencies.filter { $0["uri"]?.stringValue == sourceURI }
            .map { $0["digest"]?["gitCommit"]?.stringValue }
        guard statement["predicate"]?["runDetails"]?["builder"]?["id"]?.stringValue == builderID,
              definition["buildType"]?.stringValue == buildType,
              (definition["externalParameters"] ?? .object([:])) == .object(externalParameters),
              sourceRevisions == [sourceCommit]
        else { throw Failure.buildMismatch }
        let inventories = subjects.filter { $0["name"]?.stringValue == "sbom.cdx.json" }
        let sbomDigest = inventories.first?["digest"]?["sha256"]?.stringValue
        guard inventories.isEmpty ||
            (inventories.count == 1 && sbomDigest?.utf8.count == 64 && sbomDigest.map(Self.isLowercaseHex) == true)
        else { throw Failure.invalidStatement }
        return Verified(documentSHA256: SourceArchiveChecksum.sha256Hex(Array(document)),
                        archiveSHA256: archiveSHA256, builderID: builderID, sbomSHA256: sbomDigest)
    }

    private static func decodeBase64(_ value: String) -> Data? {
        let standard = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = standard.utf8.count % 4
        guard remainder != 1, remainder == 0 || !standard.contains("=") else { return nil }
        return Data(base64Encoded: standard + String(repeating: "=", count: (4 - remainder) % 4))
    }

    private static func isLowercaseHex(_ value: String) -> Bool {
        value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

}
