import Foundation
@testable import RegistryCore
import XCTest

final class CycloneDXEvidenceTests: XCTestCase {
    func testBindingUsesOriginalBytesAndDoesNotResolveExternalReferences() throws {
        let bytes = Data(#"{"bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"Tool","externalReferences":[{"type":"website","url":"https://never-request.example.invalid/"}]}]}"#.utf8)
        let proof = provenance(bytes)
        let linked = try CycloneDXEvidence.link(bytes, to: proof)
        XCTAssertEqual(linked.documentSHA256, proof.sbomSHA256)
        XCTAssertEqual(linked.provenanceSHA256, proof.documentSHA256)
        XCTAssertEqual(linked.archiveSHA256, proof.archiveSHA256)
        XCTAssertThrowsError(try CycloneDXEvidence.link(bytes + Data(" ".utf8), to: proof)) {
            XCTAssertEqual($0 as? CycloneDXEvidence.Failure, .unboundDocument)
        }
    }

    func testRejectsUnsupportedFormatsDuplicateFieldsAndMalformedComponents() {
        for document in [
            #"{"bomFormat":"CycloneDX","specVersion":"1.6"}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","specVersion":"1.7"}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","components":{}}"#,
            #"{"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"component":{"type":"library"}}}"#,
        ] {
            let bytes = Data(document.utf8)
            XCTAssertThrowsError(try CycloneDXEvidence.link(bytes, to: provenance(bytes))) {
                XCTAssertEqual($0 as? CycloneDXEvidence.Failure, .invalidDocument)
            }
        }
    }

    func testComponentsAndBytesAreBoundedIncludingNestedInventory() throws {
        let component = #"{"type":"library","name":"Tool"}"#
        let list = Array(repeating: component, count: CycloneDXEvidence.maximumComponents).joined(separator: ",")
        let bytes = Data(("{\"bomFormat\":\"CycloneDX\",\"specVersion\":\"1.7\",\"components\":["
            + "{\"type\":\"application\",\"name\":\"root\",\"components\":[" + list + "]}]}").utf8)
        XCTAssertThrowsError(try CycloneDXEvidence.link(bytes, to: provenance(bytes))) {
            XCTAssertEqual($0 as? CycloneDXEvidence.Failure, .componentLimitExceeded)
        }
        let oversized = Data(repeating: 32, count: CycloneDXEvidence.maximumDocumentBytes + 1)
        XCTAssertThrowsError(try CycloneDXEvidence.link(oversized, to: provenance(Data()))) {
            XCTAssertEqual($0 as? CycloneDXEvidence.Failure, .oversized)
        }
    }

    private func provenance(_ bytes: Data) -> BuildProvenance.Verified {
        .init(documentSHA256: String(repeating: "a", count: 64), archiveSHA256: String(repeating: "b", count: 64),
              builderID: "builder", sbomSHA256: SourceArchiveChecksum.sha256Hex(Array(bytes)))
    }
}
