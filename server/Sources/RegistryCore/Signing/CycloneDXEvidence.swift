import Foundation

public enum CycloneDXEvidence {
    public static let maximumDocumentBytes = 4 * 1_048_576
    public static let maximumComponents = 10_000

    public enum Failure: Error, Equatable {
        case oversized, invalidDocument, unboundDocument, componentLimitExceeded
    }

    public struct Linked: Equatable, Sendable {
        public let documentSHA256: String
        public let provenanceSHA256: String
        public let archiveSHA256: String
    }

    /// Confirms binding to the exact signed bytes and checks the software inventory structure.
    /// Complete schema and policy evaluation are independent of this linkage.
    public static func link(_ document: Data, to provenance: BuildProvenance.Verified) throws -> Linked {
        guard document.count <= maximumDocumentBytes else { throw Failure.oversized }
        let digest = SourceArchiveChecksum.sha256Hex(Array(document))
        guard digest == provenance.sbomSHA256 else { throw Failure.unboundDocument }
        guard let bom = try? JSONValue.parse(document, rejectDuplicateKeys: true),
              bom["bomFormat"]?.stringValue == "CycloneDX", bom["specVersion"]?.stringValue == "1.7"
        else { throw Failure.invalidDocument }
        if let version = bom["version"], (version.intValue ?? 0) < 1 {
            throw Failure.invalidDocument
        }
        var pending = try components(bom["components"])
        if let metadata = bom["metadata"] {
            guard metadata.objectValue != nil else { throw Failure.invalidDocument }
            if let component = metadata["component"] { pending.append(component) }
        }
        var count = 0
        while let component = pending.popLast() {
            count += 1
            guard count <= maximumComponents else { throw Failure.componentLimitExceeded }
            guard let type = component["type"]?.stringValue, componentTypes.contains(type),
                  let name = component["name"]?.stringValue, !name.isEmpty
            else { throw Failure.invalidDocument }
            pending.append(contentsOf: try components(component["components"]))
            guard count + pending.count <= maximumComponents else { throw Failure.componentLimitExceeded }
        }
        return Linked(documentSHA256: digest, provenanceSHA256: provenance.documentSHA256,
                      archiveSHA256: provenance.archiveSHA256)
    }

    private static func components(_ value: JSONValue?) throws -> [JSONValue] {
        guard let value else { return [] }
        guard let items = value.arrayValue else { throw Failure.invalidDocument }
        guard items.count <= maximumComponents else { throw Failure.componentLimitExceeded }
        return items
    }

    private static let componentTypes: Set<String> = [
        "application", "framework", "library", "container", "platform", "operating-system", "device",
        "device-driver", "firmware", "file", "machine-learning-model", "data", "cryptographic-asset",
    ]
}
