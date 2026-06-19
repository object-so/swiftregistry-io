import Foundation
import Testing
@testable import RegistryCore

/// 신뢰할 수 없는 zip을 제어 가능한 필드로 합성하는 **테스트 전용** 빌더(method/flags/선언 크기/made-by/
/// 외부 속성을 직접 지정해 검증기의 보안 분기를 자극한다 — 실제 압축은 필요 없다, 검증기는 CD만 읽음).
struct MinimalZip {
    struct Entry {
        var name: String                        // central directory 파일명
        var localName: String? = nil            // local header 파일명(기본 = name; 불일치 테스트용)
        var localMethod: UInt16? = nil          // local header 압축 방식(기본 = method; LFH/CD 불일치 테스트용)
        var localFlags: UInt16? = nil           // local header flags(기본 = flags; LFH/CD 불일치 테스트용)
        var method: UInt16 = 0
        var flags: UInt16 = 0
        var compSize: UInt32
        var uncompSize: UInt32
        var crc: UInt32? = nil                  // nil → CRC32(data) 자동(stored). deflate는 비압축 CRC 명시.
        var versionMadeBy: UInt16 = 20          // 상위 바이트 = host(0 = MS-DOS)
        var externalAttrs: UInt32 = 0
        var data: [UInt8] = []
    }

    static func build(_ entries: [Entry]) -> [UInt8] {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] {
            [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
        }
        var out: [UInt8] = []
        var central: [UInt8] = []
        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let localNameBytes = Array((entry.localName ?? entry.name).utf8)
            let crc = entry.crc ?? CRC32.checksum(entry.data)
            let offset = UInt32(out.count)
            out += [0x50, 0x4b, 0x03, 0x04]
            out += le16(20) + le16(entry.localFlags ?? entry.flags) + le16(entry.localMethod ?? entry.method)
            out += le16(0) + le16(0)
            out += le32(crc) + le32(entry.compSize) + le32(entry.uncompSize)
            out += le16(UInt16(localNameBytes.count)) + le16(0)
            out += localNameBytes + entry.data
            central += [0x50, 0x4b, 0x01, 0x02]
            central += le16(entry.versionMadeBy) + le16(20) + le16(entry.flags) + le16(entry.method)
            central += le16(0) + le16(0)
            central += le32(crc) + le32(entry.compSize) + le32(entry.uncompSize)
            central += le16(UInt16(nameBytes.count)) + le16(0) + le16(0)
            central += le16(0) + le16(0) + le32(entry.externalAttrs)
            central += le32(offset)
            central += nameBytes
        }
        let cdOffset = UInt32(out.count)
        let cdSize = UInt32(central.count)
        out += central
        out += [0x50, 0x4b, 0x05, 0x06]
        out += le16(0) + le16(0)
        out += le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        out += le32(cdSize) + le32(cdOffset)
        out += le16(0)
        return out
    }
}

@Suite struct ArchiveValidatorTests {
    /// case 이름만 매칭(연관값 무시)으로 throw를 검증한다.
    private func expectCase(_ body: () throws -> Void, _ match: (ArchiveValidationError) -> Bool,
                            _ comment: Comment = "", sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            try body()
            Issue.record("기대한 throw가 없었습니다 \(comment)", sourceLocation: sourceLocation)
        } catch let error as ArchiveValidationError {
            if !match(error) { Issue.record("잘못된 case: \(error) \(comment)", sourceLocation: sourceLocation) }
        } catch {
            Issue.record("잘못된 오류 타입: \(error) \(comment)", sourceLocation: sourceLocation)
        }
    }

    private func stored(_ name: String, _ content: [UInt8]) -> (name: String, content: [UInt8]) { (name, content) }

    // MARK: - 정상 경로

    @Test func validStoredArchivePasses() throws {
        let zip = ZipArchive.make(files: [
            stored("Package.swift", Array("// swift-tools-version:5.9\n".utf8)),
            stored("Sources/example/Example.swift", Array("public struct Example {}\n".utf8)),
        ])
        let result = try ArchiveValidator.validate(zip)
        #expect(result.entries.count == 2)
        #expect(result.totalUncompressed == result.totalCompressed)   // stored → 동일
        #expect(result.entries.contains { $0.path == "Package.swift" })
    }

    // MARK: - 한도(413류)

    @Test func tooManyFilesRejected() {
        let zip = ZipArchive.make(files: [stored("a", [1]), stored("b", [2])])
        let limits = ArchiveLimits(maxArchiveBytes: .max, maxFileCount: 1, maxFileUncompressedBytes: .max,
                                   maxUncompressedTotalBytes: .max, maxCompressionRatio: 1000, minRatioCheckCompressedBytes: .max)
        expectCase({ _ = try ArchiveValidator.validate(zip, limits: limits) }) { if case .tooManyFiles = $0 { true } else { false } }
    }

    @Test func fileTooLargeRejected() {
        let zip = ZipArchive.make(files: [stored("big.bin", [UInt8](repeating: 0, count: 100))])
        let limits = ArchiveLimits(maxArchiveBytes: .max, maxFileCount: 100, maxFileUncompressedBytes: 10,
                                   maxUncompressedTotalBytes: .max, maxCompressionRatio: 1000, minRatioCheckCompressedBytes: .max)
        expectCase({ _ = try ArchiveValidator.validate(zip, limits: limits) }) { if case .fileTooLarge = $0 { true } else { false } }
    }

    @Test func totalUncompressedTooLargeRejected() {
        let zip = ZipArchive.make(files: [stored("a", [UInt8](repeating: 0, count: 100)), stored("b", [UInt8](repeating: 0, count: 100))])
        let limits = ArchiveLimits(maxArchiveBytes: .max, maxFileCount: 100, maxFileUncompressedBytes: .max,
                                   maxUncompressedTotalBytes: 150, maxCompressionRatio: 1000, minRatioCheckCompressedBytes: .max)
        expectCase({ _ = try ArchiveValidator.validate(zip, limits: limits) }) { if case .uncompressedTooLarge = $0 { true } else { false } }
    }

    @Test func archiveTooLargeRejected() {
        let zip = ZipArchive.make(files: [stored("a", [1, 2, 3])])
        let limits = ArchiveLimits(maxArchiveBytes: 10, maxFileCount: 100, maxFileUncompressedBytes: .max,
                                   maxUncompressedTotalBytes: .max, maxCompressionRatio: 1000, minRatioCheckCompressedBytes: .max)
        expectCase({ _ = try ArchiveValidator.validate(zip, limits: limits) }) { if case .archiveTooLarge = $0 { true } else { false } }
    }

    @Test func compressionRatioBombRejected() {
        // method 8, 압축 2000B(비율 검사 floor 1024 이상)인데 비압축 400000B 선언 → 비율 200 > 100.
        let zip = MinimalZip.build([.init(name: "bomb", method: 8, compSize: 2000, uncompSize: 400_000, data: [UInt8](repeating: 0, count: 2000))])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .compressionRatioExceeded = $0 { true } else { false } }
    }

    // MARK: - 구조/보안(422류)

    @Test func zipSlipRejected() {
        let zip = ZipArchive.make(files: [stored("../evil.txt", [1])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .pathTraversal = $0 { true } else { false } }
    }

    @Test func unsupportedMethodRejected() {
        let zip = MinimalZip.build([.init(name: "x", method: 99, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .unsupportedCompressionMethod = $0 { true } else { false } }
    }

    @Test func encryptedRejected() {
        let zip = MinimalZip.build([.init(name: "x", method: 0, flags: 0x0001, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .encryptedEntry = $0 { true } else { false } }
    }

    @Test func duplicateEntryRejected() {
        let zip = MinimalZip.build([
            .init(name: "Package.swift", method: 0, compSize: 1, uncompSize: 1, data: [1]),
            .init(name: "Package.swift", method: 0, compSize: 1, uncompSize: 1, data: [2]),
        ])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .duplicateEntry = $0 { true } else { false } }
    }

    @Test func symlinkEntryRejected() {
        // host=3(Unix), 외부 속성 상위 16비트 = S_IFLNK(0xA000) | 0777.
        let zip = MinimalZip.build([.init(name: "link", method: 0, compSize: 0, uncompSize: 0,
                                          versionMadeBy: (3 << 8) | 20, externalAttrs: 0xA1FF_0000)])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .symlinkEntry = $0 { true } else { false } }
    }

    @Test func storedSizeMismatchRejected() {
        let zip = MinimalZip.build([.init(name: "x", method: 0, compSize: 10, uncompSize: 20, data: [UInt8](repeating: 0, count: 10))])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .storedSizeMismatch = $0 { true } else { false } }
    }

    @Test func malformedRejected() {
        expectCase({ _ = try ArchiveValidator.validate([1, 2, 3]) }) { if case .malformedZip = $0 { true } else { false } }
        expectCase({ _ = try ArchiveValidator.validate([UInt8](repeating: 0x41, count: 200)) }) { if case .malformedZip = $0 { true } else { false } }
    }

    // MARK: - checkPath 직접

    @Test func checkPathAllowsNormalPaths() throws {
        try ArchiveValidator.checkPath("Package.swift")
        try ArchiveValidator.checkPath("Sources/example/Example.swift")
        try ArchiveValidator.checkPath("dir/")   // 디렉터리 엔트리
    }

    @Test func checkPathRejectsTraversal() {
        // `..`/절대/드라이브/백슬래시/NUL + 정규화 별칭(`.`/내부 `//`)도 거부.
        for bad in ["../x", "a/../b", "/abs/x", "C:\\win", "a\\b", "x\u{0000}y", "..", "sub/..",
                    ".", "./x", "Sources/./Foo.swift", "Sources//Foo.swift", "a/.", "x//"] {
            expectCase({ try ArchiveValidator.checkPath(bad) }, { if case .pathTraversal = $0 { true } else { false } }, "path=\(bad)")
        }
    }

    @Test func localDataOverlappingCentralDirectoryRejected() {
        // CD가 선언한 compSize가 실제 데이터보다 커서 데이터 범위가 central directory를 침범 → 거부.
        let zip = MinimalZip.build([.init(name: "x", method: 0, compSize: 6, uncompSize: 6, data: [1])])   // 실제 1B, 선언 6B
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .malformedZip = $0 { true } else { false } }
    }

    @Test func emptyDeflatePayloadRejected() {
        // method 8, 압축 0인데 비압축 > 0 → 추출 불가, 거부(비율 floor 우회 차단).
        let zip = MinimalZip.build([.init(name: "x", method: 8, compSize: 0, uncompSize: 100, data: [])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .emptyDeflatePayload = $0 { true } else { false } }
    }

    @Test func storedCrcMismatchRejected() {
        // stored 엔트리의 CD CRC가 실제 바이트와 불일치 → 손상으로 거부.
        let zip = MinimalZip.build([.init(name: "x", method: 0, compSize: 4, uncompSize: 4, crc: 0xDEAD_BEEF, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .crcMismatch = $0 { true } else { false } }
    }

    @Test func fileDirectoryCollisionRejected() {
        // "Sources"(파일) + "Sources/"(디렉터리)는 추출 시 같은 경로 → 거부(trailing slash 정규화 dedup).
        let zip = ZipArchive.make(files: [stored("Sources", [1]), stored("Sources/", [])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .duplicateEntry = $0 { true } else { false } }
    }

    @Test func implicitFileDirectoryCollisionRejected() {
        // 명시적 디렉터리 엔트리가 없어도 파일 `Sources` + 파일 `Sources/Foo.swift`는 `Sources`를 파일이자
        // 디렉터리로 요구 → 거부.
        let zip = ZipArchive.make(files: [stored("Sources", [1]), stored("Sources/Foo.swift", [2])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .pathCollision = $0 { true } else { false } }
    }

    @Test func localHeaderMethodMismatchRejected() {
        // CD는 stored(0)인데 LFH는 deflate(8) → extractor가 LFH method로 추출하므로 위장으로 거부.
        let zip = MinimalZip.build([.init(name: "Package.swift", localMethod: 8, method: 0, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .malformedZip = $0 { true } else { false } }
    }

    @Test func localHeaderFlagsMismatchRejected() {
        // CD flags는 clear인데 LFH가 bit0(암호화)을 켬 → extractor가 LFH를 따르므로 위장으로 거부.
        let zip = MinimalZip.build([.init(name: "x", localFlags: 0x0001, method: 0, flags: 0, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .malformedZip = $0 { true } else { false } }
    }

    @Test func strongEncryptionRejected() {
        // GP bit 6(strong encryption)만 켜도 암호화로 거부(bit 0 없이도).
        let zip = MinimalZip.build([.init(name: "x", method: 0, flags: 0x0040, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .encryptedEntry = $0 { true } else { false } }
    }

    @Test func inflateFailureWrappedAsValidationError() {
        // inflate가 던지는 구체 오류(손상 deflate/zlib cap-abort)는 ArchiveValidationError로 변환되어야 한다
        // (호출자가 422로 매핑 — 500 방지).
        struct ZlibError: Error {}
        let zip = MinimalZip.build([.init(name: "x", method: 8, compSize: 100, uncompSize: 100, data: [UInt8](repeating: 0, count: 100))])
        let inflate: ManifestExtractor.Inflate = { _, _ in throw ZlibError() }
        expectCase({ _ = try ArchiveValidator.validate(zip, inflate: inflate) }) { if case .deflateVerificationFailed = $0 { true } else { false } }
    }

    @Test func deflateForgedSizeBombRejected() {
        // CD는 작은 비압축(2000)을 선언해 비율 검사를 통과하지만, 실제 스트림은 더 크게 펴진다(stub 5000) →
        // validate가 실제 출력 크기를 메타데이터와 대조해 거부(위조 크기 폭탄 차단).
        let zip = MinimalZip.build([.init(name: "Big.bin", method: 8, compSize: 2000, uncompSize: 2000,
                                          data: [UInt8](repeating: 0, count: 2000))])
        let inflate: ManifestExtractor.Inflate = { _, _ in [UInt8](repeating: 0, count: 5000) }   // 선언보다 큼
        expectCase({ _ = try ArchiveValidator.validate(zip, inflate: inflate) }) { if case .deflateVerificationFailed = $0 { true } else { false } }
    }

    @Test func rangeCoverageDetectsGapsAndOverlaps() throws {
        // 정확히 타일링([0, end)) → 통과.
        try ArchiveValidator.checkRangeCoverage([(start: 0, end: 50), (start: 50, end: 100)], dataRegionEnd: 100)
        // 겹침 → 거부.
        expectCase({ try ArchiveValidator.checkRangeCoverage([(start: 0, end: 60), (start: 50, end: 100)], dataRegionEnd: 100) },
                   { if case .overlappingEntries = $0 { true } else { false } })
        // 내부 빈틈(gap) → 거부.
        expectCase({ try ArchiveValidator.checkRangeCoverage([(start: 0, end: 40), (start: 50, end: 100)], dataRegionEnd: 100) },
                   { if case .overlappingEntries = $0 { true } else { false } })
        // CD 직전 빈틈 → 거부.
        expectCase({ try ArchiveValidator.checkRangeCoverage([(start: 0, end: 50)], dataRegionEnd: 100) },
                   { if case .overlappingEntries = $0 { true } else { false } })
    }

    @Test func dataDescriptorRejected() {
        // GP bit 3(data descriptor) 엔트리는 거부(소스 아카이브는 bit 3를 쓰지 않음 + range coverage 빈틈 유발).
        let zip = MinimalZip.build([.init(name: "x", method: 0, flags: 0x0008, compSize: 4, uncompSize: 4, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .dataDescriptorUnsupported = $0 { true } else { false } }
    }

    @Test func dosDirectoryAttributeOnFileRejected() {
        // FAT/MS-DOS 디렉터리 비트(외부 속성 하위 0x10)가 비-디렉터리 경로에 설정된 위장 → 거부.
        let zip = MinimalZip.build([.init(name: "Package.swift", method: 0, compSize: 4, uncompSize: 4, externalAttrs: 0x10, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .fileTypeMismatch = $0 { true } else { false } }
    }

    @Test func unicodeNFCNFDDuplicateRejected() {
        // 동일 정규형(NFC)인 NFC/NFD 경로는 정규화-둔감 FS에서 별칭 → 중복으로 거부.
        let nfc = "Caf\u{00E9}.swift"           // é = U+00E9 (precomposed)
        let nfd = "Cafe\u{0301}.swift"          // e + U+0301 (combining acute)
        let zip = ZipArchive.make(files: [stored(nfc, [1]), stored(nfd, [2])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .duplicateEntry = $0 { true } else { false } }
    }

    @Test func directoryModeOnFilePathRejected() {
        // "Package.swift"에 S_IFDIR(0x4000) mode + stored 바이트 → 클라이언트가 디렉터리로 추출할 위장, 거부.
        let zip = MinimalZip.build([.init(name: "Package.swift", method: 0, compSize: 4, uncompSize: 4,
                                          versionMadeBy: (3 << 8) | 20, externalAttrs: 0x41ED_0000, data: [1, 2, 3, 4])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .fileTypeMismatch = $0 { true } else { false } }
    }

    @Test func directoryWithPayloadRejected() {
        // "libs/"(디렉터리)인데 method 8 + 선언 크기 보유 → bomb 한도 우회 시도, 거부.
        let zip = MinimalZip.build([.init(name: "libs/", method: 8, compSize: 10, uncompSize: 10_000, data: [UInt8](repeating: 0, count: 10))])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .storedSizeMismatch = $0 { true } else { false } }
    }

    // MARK: - checkFileType 직접

    @Test func checkFileTypeAllowsRegularAndDirAndNoMode() throws {
        try ArchiveValidator.checkFileType(entry(madeBy: 3, mode: 0x8000))            // Unix regular(파일)
        try ArchiveValidator.checkFileType(entry(madeBy: 3, mode: 0x4000, path: "d/")) // Unix dir(trailing slash 정합)
        try ArchiveValidator.checkFileType(entry(madeBy: 0, mode: 0))                 // mode 미설정(진짜 MS-DOS) → 허용
        try ArchiveValidator.checkFileType(entry(madeBy: 3, mode: 0x01A4))            // 퍼미션만(0644, 타입 비트 없음) → 허용
    }

    @Test func checkFileTypeRejectsSpecialRegardlessOfHost() {
        // host 바이트와 무관하게(0으로 위장해도) Unix mode가 있으면 검사 — symlink/특수파일 거부.
        for host: UInt8 in [3, 0, 19] {
            for mode: UInt16 in [0xA000 /*lnk*/, 0x6000 /*blk*/, 0x2000 /*chr*/, 0x1000 /*fifo*/, 0xC000 /*sock*/] {
                expectCase({ try ArchiveValidator.checkFileType(entry(madeBy: host, mode: mode)) },
                           { if case .symlinkEntry = $0 { true } else { false } }, "host=\(host) mode=\(String(mode, radix: 16))")
            }
        }
    }

    // MARK: - 회귀(적대적 리뷰)

    @Test func subFloorCompressionRatioBombRejected() {
        // comp=1(aggregate floor 1024 미만)인데 uncomp=50MiB 선언 → per-entry 비율 검사가 잡는다.
        let zip = MinimalZip.build([.init(name: "bomb", method: 8, compSize: 1, uncompSize: 52_428_800, data: [0])])   // 50 MiB
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .compressionRatioExceeded = $0 { true } else { false } }
    }

    @Test func caseInsensitiveDuplicateRejected() {
        // Package.swift + package.swift → case-fold 충돌(클라이언트 FS 모호) 거부.
        let zip = ZipArchive.make(files: [stored("Package.swift", [1]), stored("package.swift", [2])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .caseInsensitiveDuplicate = $0 { true } else { false } }
    }

    @Test func localHeaderNameMismatchRejected() {
        // CD 이름은 Package.swift(검사 통과)지만 local header 이름은 ../evil → CD/local 불일치 거부.
        let zip = MinimalZip.build([.init(name: "Package.swift", localName: "../evil", method: 0, compSize: 1, uncompSize: 1, data: [1])])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .malformedZip = $0 { true } else { false } }
    }

    @Test func directoryWithSymlinkModeRejected() {
        // 이름은 "libs/"(디렉터리처럼 보임)지만 host=0 + S_IFLNK mode → 디렉터리 누적 생략 전에 거부.
        let zip = MinimalZip.build([.init(name: "libs/", method: 0, compSize: 0, uncompSize: 0,
                                          versionMadeBy: 20, externalAttrs: 0xA1FF_0000)])
        expectCase({ _ = try ArchiveValidator.validate(zip) }) { if case .symlinkEntry = $0 { true } else { false } }
    }

    private func entry(madeBy: UInt8, mode: UInt16, path: String = "x") -> ZipEntry {
        ZipEntry(path: path, compressionMethod: 0, compressedSize: 0, uncompressedSize: 0, crc32: 0,
                 generalPurposeFlags: 0, madeByHost: madeBy, externalAttributes: UInt32(mode) << 16, localHeaderOffset: 0)
    }
}
