import Testing
@testable import RegistryCore

/// ``PublishErrorMapper`` — 발행 도메인 오류 → problem+json 상태 매핑(순수, DB/HTTP 무관).
@Suite struct PublishErrorMapperTests {
    @Test func archiveLimitErrorsMapTo413() {
        let cases: [ArchiveValidationError] = [
            .archiveTooLarge(1),
            .tooManyFiles(1),
            .fileTooLarge(entry: "a", size: 1),
            .uncompressedTooLarge(total: 1),
            .compressionRatioExceeded(2),
        ]
        for error in cases {
            #expect(PublishErrorMapper.problem(for: error).status == 413)
            #expect(PublishErrorMapper.problem(for: error).title == "Payload Too Large")
        }
    }

    @Test func archiveStructuralErrorsMapTo422() {
        let cases: [ArchiveValidationError] = [
            .malformedZip(.zip64Unsupported),
            .pathTraversal("x"),
            .symlinkEntry("x"),
            .unsupportedCompressionMethod(method: 99, entry: "x"),
            .encryptedEntry("x"),
            .duplicateEntry("x"),
            .caseInsensitiveDuplicate("x"),
            .storedSizeMismatch("x"),
            .crcMismatch("x"),
            .emptyDeflatePayload("x"),
            .pathCollision("x"),
            .overlappingEntries("x"),
            .deflateVerificationFailed("x"),
            .deflateInflateUnavailable,
            .fileTypeMismatch("x"),
            .dataDescriptorUnsupported("x"),
        ]
        for error in cases {
            #expect(PublishErrorMapper.problem(for: error).status == 422)
            #expect(PublishErrorMapper.problem(for: error).title == "Unprocessable Entity")
        }
    }

    @Test func manifestLimitErrorsMapTo413() {
        let cases: [ManifestExtractionError] = [.manifestTooLarge("x"), .tooManyManifests(1), .manifestsTooLarge(1)]
        for error in cases {
            #expect(PublishErrorMapper.problem(for: error).status == 413)
        }
    }

    @Test func manifestStructuralErrorsMapTo422() {
        let cases: [ManifestExtractionError] = [
            .missingManifest,
            .missingToolsDirective("x"),
            .manifestNotUTF8("x"),
            .emptyManifest("x"),
            .manifestMetadataMismatch("x"),
            .duplicateManifestVersion("x"),
            .deflateNotSupported("x"),
        ]
        for error in cases {
            #expect(PublishErrorMapper.problem(for: error).status == 422)
        }
    }

    @Test func carriesDescriptionDetailAndInstance() {
        let problem = PublishErrorMapper.problem(for: .pathTraversal("evil/../x"), instance: "/acme/tool/1.0.0")
        #expect(problem.status == 422)
        #expect(problem.instance == "/acme/tool/1.0.0")
        #expect(problem.detail?.isEmpty == false)
    }

    @Test func manifestProblemCarriesInstance() {
        let problem = PublishErrorMapper.problem(for: .missingManifest, instance: "/acme/tool/1.0.0")
        #expect(problem.status == 422)
        #expect(problem.instance == "/acme/tool/1.0.0")
    }
}
