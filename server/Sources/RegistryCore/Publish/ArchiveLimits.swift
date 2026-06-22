import Foundation

/// publish 소스 아카이브 검증 한도(검증기·API가 공유하는 단일 출처). API는 configure 시 환경변수로
/// 오버라이드한다. 모든 값은 미신뢰 입력에 대한 자원 고갈/zip-bomb 방어용 상한이다.
public struct ArchiveLimits: Sendable, Equatable {
    /// 업로드 zip의 on-disk 바이트 상한(파싱 전·HTTP 본문 수집 단계에서 강제).
    public let maxArchiveBytes: Int
    /// 엔트리(파일) 개수 상한.
    public let maxFileCount: Int
    /// 단일 엔트리의 선언 비압축 크기 상한.
    public let maxFileUncompressedBytes: Int
    /// 전체 엔트리 비압축 크기 합 상한(zip-bomb 절대 방어).
    public let maxUncompressedTotalBytes: Int
    /// 압축비(비압축 합 / 압축 합) 상한(zip-bomb 상대 방어).
    public let maxCompressionRatio: Double
    /// 압축 합이 이 값 미만이면 비율 검사를 생략한다(작은 아카이브의 오탐 방지).
    public let minRatioCheckCompressedBytes: Int

    public init(maxArchiveBytes: Int, maxFileCount: Int, maxFileUncompressedBytes: Int,
                maxUncompressedTotalBytes: Int, maxCompressionRatio: Double, minRatioCheckCompressedBytes: Int) {
        self.maxArchiveBytes = maxArchiveBytes
        self.maxFileCount = maxFileCount
        self.maxFileUncompressedBytes = maxFileUncompressedBytes
        self.maxUncompressedTotalBytes = maxUncompressedTotalBytes
        self.maxCompressionRatio = maxCompressionRatio
        self.minRatioCheckCompressedBytes = minRatioCheckCompressedBytes
    }

    /// 운영 합리 기본값(환경변수 미설정 시).
    /// `PUBLISH_MAX_ARCHIVE_BYTES`=200MiB, `PUBLISH_MAX_FILE_COUNT`=10000,
    /// `PUBLISH_MAX_FILE_UNCOMPRESSED_BYTES`=100MiB, `PUBLISH_MAX_UNCOMPRESSED_BYTES`=2GiB,
    /// `PUBLISH_MAX_COMPRESSION_RATIO`=100, `PUBLISH_MIN_RATIO_CHECK_COMPRESSED_BYTES`=1KiB.
    public static let `default` = ArchiveLimits(
        maxArchiveBytes: 200 * 1024 * 1024,
        maxFileCount: 10_000,
        maxFileUncompressedBytes: 100 * 1024 * 1024,
        maxUncompressedTotalBytes: 2 * 1024 * 1024 * 1024,
        maxCompressionRatio: 100.0,
        minRatioCheckCompressedBytes: 1024
    )

    /// 환경변수 lookup으로 한도를 구성한다. 각 `PUBLISH_*` 값이 **양수로 파싱되면** 그 값을, 아니면(미설정·
    /// 빈값·무효·비양수) 기본값을 유지한다(잘못된 설정이 한도를 약화시키지 않도록 fail-safe). env 접근을
    /// 클로저로 주입받아 **순수**하게 유지하므로(Vapor 비의존) 단위 테스트 가능하다. RegistryAPI가
    /// `Environment.get`을 넘겨 호출한다.
    public static func resolved(_ lookup: (String) -> String?) -> ArchiveLimits {
        func positiveInt(_ key: String, _ fallback: Int) -> Int {
            guard let raw = lookup(key), let value = Int(raw), value > 0 else { return fallback }
            return value
        }
        func positiveDouble(_ key: String, _ fallback: Double) -> Double {
            // `inf`/`infinity`는 Double로 파싱되고 > 0이지만 비율 상한을 무력화(zip-bomb 방어 약화)하므로
            // **유한**값만 허용한다(nan은 > 0에서 이미 탈락).
            guard let raw = lookup(key), let value = Double(raw), value > 0, value.isFinite else { return fallback }
            return value
        }
        let base = ArchiveLimits.default
        return ArchiveLimits(
            maxArchiveBytes: positiveInt("PUBLISH_MAX_ARCHIVE_BYTES", base.maxArchiveBytes),
            maxFileCount: positiveInt("PUBLISH_MAX_FILE_COUNT", base.maxFileCount),
            maxFileUncompressedBytes: positiveInt("PUBLISH_MAX_FILE_UNCOMPRESSED_BYTES", base.maxFileUncompressedBytes),
            maxUncompressedTotalBytes: positiveInt("PUBLISH_MAX_UNCOMPRESSED_BYTES", base.maxUncompressedTotalBytes),
            maxCompressionRatio: positiveDouble("PUBLISH_MAX_COMPRESSION_RATIO", base.maxCompressionRatio),
            minRatioCheckCompressedBytes: positiveInt("PUBLISH_MIN_RATIO_CHECK_COMPRESSED_BYTES", base.minRatioCheckCompressedBytes)
        )
    }
}
