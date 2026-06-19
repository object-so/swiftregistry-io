import FluentKit
import Foundation
import Testing
@testable import RegistryCore

@Suite struct ManifestDocumentTests {
    private let releaseID = UUID()

    @Test func defaultManifestStoresNilToolsVersion() throws {
        let doc = try ManifestDocument(releaseID: releaseID, swiftToolsVersion: nil, filename: "Package.swift", content: "// swift-tools-version:5.7\n", isDefault: true)
        #expect(doc.swiftToolsVersion == nil)
        #expect(doc.filename == "Package.swift")
        #expect(doc.isDefault == true)
        #expect(doc.$release.id == releaseID)
    }

    @Test func versionedManifestPreservesVerbatimVersionAndFilename() throws {
        // 선언 버전 "4.0"과 파일명 토큰 "4"는 다르다(§4.3) — 둘 다 verbatim 보존(정규형 합성 금지).
        let doc = try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "4.0", filename: "Package@swift-4.swift", content: "// swift-tools-version:4.0\n", isDefault: false)
        #expect(doc.swiftToolsVersion == "4.0")
        #expect(doc.filename == "Package@swift-4.swift")
        #expect(doc.isDefault == false)
    }

    @Test func rejectsEmptyContentAndFilename() {
        #expect(throws: ManifestDocumentError.emptyContent) {
            try ManifestDocument(releaseID: releaseID, filename: "Package.swift", content: "  \n\t ", isDefault: true)
        }
        #expect(throws: ManifestDocumentError.emptyFilename) {
            try ManifestDocument(releaseID: releaseID, filename: "   ", content: "// x\n", isDefault: true)
        }
    }

    @Test func rejectsInconsistentDefaultShape() {
        // 기본인데 tools 존재.
        #expect(throws: ManifestDocumentError.inconsistentDefault) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package.swift", content: "// x\n", isDefault: true)
        }
        // 버전별인데 tools nil.
        #expect(throws: ManifestDocumentError.inconsistentDefault) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: nil, filename: "Package@swift-5.9.swift", content: "// x\n", isDefault: false)
        }
    }

    @Test func rejectsInvalidToolsVersion() {
        #expect(throws: ManifestDocumentError.invalidToolsVersion("5.9.0.1")) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9.0.1", filename: "Package@swift-5.9.swift", content: "// x\n", isDefault: false)
        }
    }
}
