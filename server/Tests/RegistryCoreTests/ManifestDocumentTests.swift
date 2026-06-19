import FluentKit
import Foundation
import Testing
@testable import RegistryCore

@Suite struct ManifestDocumentTests {
    private let releaseID = UUID()

    @Test func defaultManifestStoresNilToolsVersion() throws {
        let doc = try ManifestDocument(releaseID: releaseID, swiftToolsVersion: nil, content: "// swift-tools-version:5.7\n", isDefault: true)
        #expect(doc.swiftToolsVersion == nil)
        #expect(doc.isDefault == true)
        #expect(doc.$release.id == releaseID)
    }

    @Test func versionedManifestStoresCanonicalToolsVersion() throws {
        // "5.9.0" → 정규형 "5.9"로 저장(CHECK도 .0 patch 거부).
        let doc = try ManifestDocument(releaseID: releaseID, swiftToolsVersion: try SwiftToolsVersion("5.9.0"), content: "// swift-tools-version:5.9\n", isDefault: false)
        #expect(doc.swiftToolsVersion == "5.9")
        #expect(doc.isDefault == false)
    }

    @Test func rejectsEmptyContent() {
        #expect(throws: ManifestDocumentError.emptyContent) {
            try ManifestDocument(releaseID: releaseID, content: "", isDefault: true)
        }
        #expect(throws: ManifestDocumentError.emptyContent) {
            try ManifestDocument(releaseID: releaseID, content: "   \n\t ", isDefault: true)
        }
    }
}
