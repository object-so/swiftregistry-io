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

    @Test func rejectsEmptyContent() {
        #expect(throws: ManifestDocumentError.emptyContent) {
            try ManifestDocument(releaseID: releaseID, filename: "Package.swift", content: "  \n\t ", isDefault: true)
        }
    }

    @Test func rejectsUnrecognizedFilename() {
        // 기본은 정확히 "Package.swift"여야 한다.
        #expect(throws: ManifestDocumentError.invalidFilename("Manifest.swift")) {
            try ManifestDocument(releaseID: releaseID, filename: "Manifest.swift", content: "// x\n", isDefault: true)
        }
        // 버전별은 "Package@swift-<digits>.swift" 형식이어야 한다.
        #expect(throws: ManifestDocumentError.invalidFilename("Package@swift-5.backup")) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-5.backup", content: "// swift-tools-version:5.9\n", isDefault: false)
        }
        #expect(ManifestDocument.isRecognizedFilename("Package@swift-5.9.swift", isDefault: false))
        #expect(ManifestDocument.isRecognizedFilename("Package@swift-4.swift", isDefault: false))
        #expect(ManifestDocument.isRecognizedFilename("Package@swift-5.9.1.swift", isDefault: false))
        #expect(!ManifestDocument.isRecognizedFilename("Package@swift-.swift", isDefault: false))
        // 1~3 컴포넌트만 인식(SwiftPM 규칙) — 4 컴포넌트는 거부.
        #expect(!ManifestDocument.isRecognizedFilename("Package@swift-5.9.1.2.swift", isDefault: false))
    }

    @Test func rejectsInconsistentDefaultShape() {
        #expect(throws: ManifestDocumentError.inconsistentDefault) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package.swift", content: "// x\n", isDefault: true)
        }
        #expect(throws: ManifestDocumentError.inconsistentDefault) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: nil, filename: "Package@swift-5.9.swift", content: "// x\n", isDefault: false)
        }
    }

    @Test func rejectsInvalidToolsVersion() {
        #expect(throws: ManifestDocumentError.invalidToolsVersion("5")) {
            // bare major는 선언값으로 무효.
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5", filename: "Package@swift-5.swift", content: "// swift-tools-version:5\n", isDefault: false)
        }
    }

    @Test func rejectsToolsVersionMismatchWithContent() {
        // 선언값 "5.9"인데 본문은 "// swift-tools-version:4.0" → 불일치 거부.
        #expect(throws: ManifestDocumentError.toolsVersionMismatch(declared: "5.9", inContent: "4.0")) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-5.9.swift", content: "// swift-tools-version:4.0\nimport X\n", isDefault: false)
        }
        // 의미상 동치("5.9" vs 본문 "5.9.0")는 허용.
        #expect(throws: Never.self) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-5.9.swift", content: "// swift-tools-version:5.9.0\n", isDefault: false)
        }
    }

    @Test func rejectsFilenameVersionMismatch() {
        // 파일명 토큰 "6"이 선언 "5.9"와 불일치 → 거부(?swift-version=6이 5.9 매니페스트를 받는 것 방지).
        #expect(throws: ManifestDocumentError.filenameVersionMismatch(filename: "Package@swift-6.swift", declared: "5.9")) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-6.swift", content: "// swift-tools-version:5.9\n", isDefault: false)
        }
        // 파일명 토큰 "4"는 선언 "4.0"과 의미상 일치 → 허용(bare major = X.0).
        #expect(throws: Never.self) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "4.0", filename: "Package@swift-4.swift", content: "// swift-tools-version:4.0\n", isDefault: false)
        }
    }

    @Test func validateInvariantsEnforcesBoundaryForBypassPaths() {
        // 빈 init() + 필드 대입/bulk import 우회 시에도 저장 경계(ManifestDocumentMiddleware)가 호출하는
        // 동일 검증: 선언 "5.9"인데 파일명 토큰 "6"이면 거부(미들웨어가 이 검증을 수행).
        #expect(throws: ManifestDocumentError.filenameVersionMismatch(filename: "Package@swift-6.swift", declared: "5.9")) {
            try ManifestDocument.validateInvariants(swiftToolsVersion: "5.9", filename: "Package@swift-6.swift", content: "// swift-tools-version:5.9\n", isDefault: false)
        }
        // 정합 케이스는 통과.
        #expect(throws: Never.self) {
            try ManifestDocument.validateInvariants(swiftToolsVersion: "5.9", filename: "Package@swift-5.9.swift", content: "// swift-tools-version:5.9\n", isDefault: false)
        }
    }

    @Test func rejectsMissingOrUnparseableToolsDirective() {
        // 버전별인데 본문 첫 줄에 디렉티브 없음 → 거부.
        #expect(throws: ManifestDocumentError.missingToolsDirective) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-5.9.swift", content: "import PackageDescription\n", isDefault: false)
        }
        // 본문 디렉티브가 파싱 불가(bare major "5") → 거부.
        #expect(throws: ManifestDocumentError.missingToolsDirective) {
            try ManifestDocument(releaseID: releaseID, swiftToolsVersion: "5.9", filename: "Package@swift-5.9.swift", content: "// swift-tools-version:5\n", isDefault: false)
        }
    }
}
