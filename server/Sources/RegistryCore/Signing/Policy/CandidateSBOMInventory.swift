import Foundation

/// Reads signed, already schema-validated bytes from candidate evidence storage.
public struct CandidateSBOMInventory: Sendable {
    public let timestamp: Date?
    public let licenses: Set<String>
    public let licenseCoverage: Bool
    public let packageURLs: [String]
    public let vulnerabilityCoverage: Bool

    public enum Failure: Error { case invalidEvidence }

    public static func read(_ document: Data, sha256: String) throws -> Self {
        guard document.count <= CycloneDXEvidence.maximumDocumentBytes,
              SourceArchiveChecksum.sha256Hex(Array(document)) == sha256,
              let bom = try? JSONValue.parse(document, rejectDuplicateKeys: true),
              bom["bomFormat"]?.stringValue == "CycloneDX", bom["specVersion"]?.stringValue == "1.7"
        else { throw Failure.invalidEvidence }
        let metadata = bom["metadata"]
        let timestamp = metadata?["timestamp"]?.stringValue.flatMap { value in
            if let precise = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) { return precise }
            return try? Date.ISO8601FormatStyle().parse(value)
        }
        let root = metadata?["component"]
        let rootReference = root?["bom-ref"]?.stringValue
        let composition = bom["compositions"]?.arrayValue ?? []
        let rootDeclarations = composition.filter { item in
            guard let rootReference else { return false }
            return (item["assemblies"]?.arrayValue ?? []).contains(.string(rootReference))
        }
        // A complete, signed component inventory excludes unsupported service assemblies from admission.
        let complete = root != nil && !rootDeclarations.isEmpty &&
            rootDeclarations.allSatisfy { $0["aggregate"]?.stringValue == "complete" } &&
            (bom["services"]?.arrayValue ?? []).isEmpty
        var licenses = Set<String>()
        var licenseCoverage = complete
        func collectLicenses(_ component: JSONValue) {
            let items = component["licenses"]?.arrayValue ?? []
            let ids = items.compactMap { $0["license"]?["id"]?.stringValue }
            licenses.formUnion(ids)
            if items.isEmpty || items.count != ids.count { licenseCoverage = false }
        }
        if let root { collectLicenses(root) }
        var pending = (bom["components"]?.arrayValue ?? []) + (root?["components"]?.arrayValue ?? [])
        var purls = Set<String>()
        var vulnerabilityCoverage = complete
        while let component = pending.popLast() {
            collectLicenses(component)
            if let purl = component["purl"]?.stringValue, isVersionedPackageURL(purl) {
                purls.insert(purl)
            } else { vulnerabilityCoverage = false }
            pending.append(contentsOf: component["components"]?.arrayValue ?? [])
        }
        return Self(timestamp: timestamp, licenses: licenses, licenseCoverage: licenseCoverage,
                    packageURLs: purls.sorted(), vulnerabilityCoverage: vulnerabilityCoverage)
    }

    private static func isVersionedPackageURL(_ value: String) -> Bool {
        guard value.hasPrefix("pkg:"), value.utf8.count <= 512,
              value.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        let path = value.prefix { $0 != "?" && $0 != "#" }
        let parts = path.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[1].isEmpty && parts[0].contains("/")
    }
}
