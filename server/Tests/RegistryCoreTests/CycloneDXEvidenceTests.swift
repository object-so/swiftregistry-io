import Foundation
@testable import RegistryCore
import Testing

struct CycloneDXEvidenceTests {
    @Test
    func bindingUsesOriginalBytesAndDoesNotResolveExternalReferences() throws {
        let bytes = Data(#"{"bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"Tool","externalReferences":[{"type":"website","url":"https://never-request.example.invalid/"}]}]}"#.utf8)
        let proof = provenance(bytes)
        let linked = try CycloneDXEvidence.link(bytes, to: proof)
        #expect(linked.documentSHA256 == proof.sbomSHA256)
        #expect(linked.provenanceSHA256 == proof.documentSHA256)
        #expect(linked.archiveSHA256 == proof.archiveSHA256)
        let thrown1 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(bytes + Data(" ".utf8), to: proof) }
        #expect((thrown1 as? CycloneDXEvidence.Failure) == .unboundDocument)
    }

    @Test
    func rejectsUnsupportedFormatsDuplicateFieldsAndMalformedComponents() {
        for document in [
            #"{"bomFormat":"CycloneDX","specVersion":"1.6"}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","specVersion":"1.7"}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","components":{}}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"component":{"type":"library"}}}"#,
        ] {
            let bytes = Data(document.utf8)
            let thrown2 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(bytes, to: provenance(bytes)) }
            #expect((thrown2 as? CycloneDXEvidence.Failure) == .invalidDocument)
        }
    }

    @Test
    func appliesBundledSchemaToCoreAndReferencedProperties() throws {
        let valid = Data(#"{"$schema":"https://ignored.example.invalid/schema.json","bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"Tool","licenses":[{"license":{"id":"Apache-2.0"}}]}]}"#.utf8)
        let declared = try CycloneDXEvidence.link(valid, to: provenance(valid))
        #expect(declared.licenseIDs == ["Apache-2.0"])
        #expect(declared.componentLicensesIdentified)
        let expressionOnly = Data(#"{"bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"Tool","licenses":[{"expression":"MIT OR Apache-2.0"}]}]}"#.utf8)
        let unresolved = try CycloneDXEvidence.link(expressionOnly, to: provenance(expressionOnly))
        #expect(unresolved.licenseIDs.isEmpty)
        #expect(!unresolved.componentLicensesIdentified)
        for document in [
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","inventedProperty":true}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"timestamp":17}}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"Tool","licenses":[{"license":{"id":"NOT-AN-SPDX-LICENSE"}}]}]}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","signature":{"bad":true}}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","dependencies":[{"ref":false}]}"#,
        ] {
            let bytes = Data(document.utf8)
            let thrown3 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(bytes, to: provenance(bytes)) }
            #expect((thrown3 as? CycloneDXEvidence.Failure) == .invalidDocument)
        }
    }

    @Test
    func componentsAndBytesAreBoundedIncludingNestedInventory() throws {
        let component = #"{"type":"library","name":"Tool"}"#
        let list = Array(repeating: component, count: CycloneDXEvidence.maximumComponents).joined(separator: ",")
        let bytes = Data(("{\"bomFormat\":\"CycloneDX\",\"specVersion\":\"1.7\",\"components\":["
            + "{\"type\":\"application\",\"name\":\"root\",\"components\":[" + list + "]}]}").utf8)
        let thrown4 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(bytes, to: provenance(bytes)) }
        #expect((thrown4 as? CycloneDXEvidence.Failure) == .componentLimitExceeded)
        let oversized = Data(repeating: 32, count: CycloneDXEvidence.maximumDocumentBytes + 1)
        let thrown5 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(oversized, to: provenance(Data())) }
        #expect((thrown5 as? CycloneDXEvidence.Failure) == .oversized)
    }

    @Test
    func rejectsSchemaWorkBeyondTheComponentComparisonBudget() {
        let values = Array(repeating: "null", count: CycloneDXEvidence.maximumComponents + 1).joined(separator: ",")
        let bytes = Data(("{\"bomFormat\":\"CycloneDX\",\"specVersion\":\"1.7\",\"services\":[" + values + "]}").utf8)
        let thrown6 = #expect(throws: (any Error).self) { try CycloneDXEvidence.link(bytes, to: provenance(bytes)) }
        #expect((thrown6 as? CycloneDXEvidence.Failure) == .schemaWorkLimitExceeded)
    }

    private func provenance(_ bytes: Data) -> BuildProvenance.Verified {
        .init(documentSHA256: String(repeating: "a", count: 64), archiveSHA256: String(repeating: "b", count: 64),
              builderID: "builder", sbomSHA256: SourceArchiveChecksum.sha256Hex(Array(bytes)))
    }
}
