import Testing
@testable import RegistryCore

/// ``ArchiveLimits/resolved(_:)`` — `PUBLISH_*` 환경변수로 한도를 구성하되 무효/비양수 값은 한도를
/// **약화시키지 않고** 기본값을 유지하는지(fail-safe) 검증한다(순수 — DB/HTTP 무관).
@Suite struct ArchiveLimitsTests {
    @Test func unsetEnvironmentUsesDefaults() {
        #expect(ArchiveLimits.resolved { _ in nil } == .default)
    }

    @Test func validOverridesApplied() {
        let env = [
            "PUBLISH_MAX_ARCHIVE_BYTES": "1000",
            "PUBLISH_MAX_FILE_COUNT": "5",
            "PUBLISH_MAX_FILE_UNCOMPRESSED_BYTES": "2000",
            "PUBLISH_MAX_UNCOMPRESSED_BYTES": "9000",
            "PUBLISH_MAX_COMPRESSION_RATIO": "50.5",
            "PUBLISH_MIN_RATIO_CHECK_COMPRESSED_BYTES": "64",
        ]
        let limits = ArchiveLimits.resolved { env[$0] }
        #expect(limits.maxArchiveBytes == 1000)
        #expect(limits.maxFileCount == 5)
        #expect(limits.maxFileUncompressedBytes == 2000)
        #expect(limits.maxUncompressedTotalBytes == 9000)
        #expect(limits.maxCompressionRatio == 50.5)
        #expect(limits.minRatioCheckCompressedBytes == 64)
    }

    @Test func partialOverrideKeepsOtherDefaults() {
        let limits = ArchiveLimits.resolved { $0 == "PUBLISH_MAX_FILE_COUNT" ? "7" : nil }
        #expect(limits.maxFileCount == 7)
        #expect(limits.maxArchiveBytes == ArchiveLimits.default.maxArchiveBytes)
        #expect(limits.maxCompressionRatio == ArchiveLimits.default.maxCompressionRatio)
    }

    @Test func nonFiniteRatioRejected() {
        // inf/infinity/overflow는 Double로 파싱되고 > 0이지만 압축비 상한을 무력화하므로 거부 → 기본 유지.
        for raw in ["inf", "infinity", "Inf", "1e400", "nan"] {
            let limits = ArchiveLimits.resolved { $0 == "PUBLISH_MAX_COMPRESSION_RATIO" ? raw : nil }
            #expect(limits.maxCompressionRatio == ArchiveLimits.default.maxCompressionRatio)
        }
    }

    @Test func invalidOrNonPositiveValuesFallBackToDefault() {
        // 0/음수/비숫자/빈값은 모두 무시하고 기본값 유지(잘못된 설정이 zip-bomb 방어를 약화시키지 못하게).
        let env = [
            "PUBLISH_MAX_ARCHIVE_BYTES": "0",
            "PUBLISH_MAX_FILE_COUNT": "-3",
            "PUBLISH_MAX_COMPRESSION_RATIO": "abc",
            "PUBLISH_MAX_UNCOMPRESSED_BYTES": "",
        ]
        #expect(ArchiveLimits.resolved { env[$0] } == .default)
    }
}
