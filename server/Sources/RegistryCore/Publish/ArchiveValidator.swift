import Foundation

/// 검증을 통과한 아카이브(엔트리 목록 + 누적 크기). ``ManifestExtractor``의 입력으로 쓴다.
public struct ValidatedArchive: Sendable, Equatable {
    public let entries: [ZipEntry]
    public let totalUncompressed: Int
    public let totalCompressed: Int
}

/// 소스 아카이브 검증 실패 사유(API edge에서 problem+json으로 매핑 — malformed/traversal/symlink/method/
/// encrypted/duplicate/sizeMismatch → 422, count/size/ratio 초과 → 413).
public enum ArchiveValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case archiveTooLarge(Int)                              // -> 413
    case malformedZip(ZipReaderError)                      // -> 422
    case pathTraversal(String)                             // Zip Slip -> 422
    case symlinkEntry(String)                              // -> 422
    case unsupportedCompressionMethod(method: UInt16, entry: String) // -> 422
    case encryptedEntry(String)                            // -> 422
    case duplicateEntry(String)                            // -> 422
    case caseInsensitiveDuplicate(String)                  // 대소문자/경로 정규화 충돌 -> 422
    case storedSizeMismatch(String)                        // -> 422
    case crcMismatch(String)                               // stored 엔트리 CRC 불일치 -> 422
    case emptyDeflatePayload(String)                       // 비압축>0인데 압축=0인 deflate -> 422
    case pathCollision(String)                             // 같은 경로를 파일과 디렉터리로 동시 사용 -> 422
    case overlappingEntries(String)                        // LFH/데이터 범위가 다른 엔트리와 겹침 -> 422
    case deflateVerificationFailed(String)                 // deflate 실제 출력이 선언 size/CRC와 불일치 -> 422
    case deflateInflateUnavailable                         // deflate 엔트리인데 inflate 미제공(fail-closed) -> 422
    case fileTypeMismatch(String)                          // Unix mode/DOS 속성 타입이 경로 형태와 불일치 -> 422
    case dataDescriptorUnsupported(String)                 // GP bit 3(data descriptor) 엔트리 -> 422
    case tooManyFiles(Int)                                 // -> 413
    case fileTooLarge(entry: String, size: Int)            // -> 413
    case uncompressedTooLarge(total: Int)                  // zip-bomb -> 413
    case compressionRatioExceeded(Double)                  // zip-bomb -> 413

    public var description: String {
        switch self {
        case .archiveTooLarge(let n): return "아카이브가 너무 큽니다(\(n) bytes)."
        case .malformedZip(let e): return "손상된 ZIP: \(e)"
        case .pathTraversal(let p): return "경로 이탈(Zip Slip) 엔트리: '\(p)'"
        case .symlinkEntry(let p): return "심볼릭 링크/특수 파일 엔트리는 거부합니다: '\(p)'"
        case .unsupportedCompressionMethod(let m, let p): return "지원하지 않는 압축 방식(\(m)) 엔트리: '\(p)'"
        case .encryptedEntry(let p): return "암호화된 엔트리는 거부합니다: '\(p)'"
        case .duplicateEntry(let p): return "중복 엔트리 이름: '\(p)'"
        case .caseInsensitiveDuplicate(let p): return "대소문자만 다른 충돌 엔트리(클라이언트 파일시스템 모호): '\(p)'"
        case .storedSizeMismatch(let p): return "stored 엔트리의 압축/비압축 크기가 불일치합니다: '\(p)'"
        case .crcMismatch(let p): return "엔트리 CRC가 일치하지 않습니다(손상): '\(p)'"
        case .emptyDeflatePayload(let p): return "deflate 엔트리에 압축 데이터가 없습니다(추출 불가): '\(p)'"
        case .pathCollision(let p): return "같은 경로가 파일과 디렉터리로 동시에 쓰였습니다: '\(p)'"
        case .overlappingEntries(let p): return "엔트리의 로컬 데이터 범위가 다른 엔트리와 겹칩니다: '\(p)'"
        case .deflateVerificationFailed(let p): return "deflate 엔트리의 실제 출력이 선언 크기/CRC와 일치하지 않습니다: '\(p)'"
        case .deflateInflateUnavailable: return "deflate 엔트리를 검증할 inflate가 제공되지 않았습니다(fail-closed)."
        case .fileTypeMismatch(let p): return "타입 속성이 경로 형태와 일치하지 않습니다(파일/디렉터리 위장): '\(p)'"
        case .dataDescriptorUnsupported(let p): return "data descriptor(GP bit 3) 엔트리는 지원하지 않습니다: '\(p)'"
        case .tooManyFiles(let n): return "파일 개수 한도 초과(\(n))."
        case .fileTooLarge(let p, let s): return "엔트리가 너무 큽니다('\(p)', \(s) bytes)."
        case .uncompressedTooLarge(let t): return "비압축 총 크기 한도 초과(\(t) bytes)."
        case .compressionRatioExceeded(let r): return "압축비 한도 초과(\(r))."
        }
    }
}

/// 신뢰할 수 없는 소스 아카이브 zip 바이트를 구조적으로 검증한다(무압축해제). ``ZipReader``로 중앙
/// 디렉터리만 읽고, 선언된 크기/개수/비율로 한도를 강제한다. `Package.swift` 존재 검증은 하지 않는다
/// (그건 ``ManifestExtractor``의 책임 — #35).
public enum ArchiveValidator {
    /// 소스 아카이브를 구조적으로 검증한다. **deflate 엔트리**는 주입된 `inflate`로 실제 스트림을 (선언 크기로
    /// 상한) 풀어 size/CRC가 메타데이터와 일치하는지 검증한다(작은 선언 크기로 비율 검사를 통과시키되 실제로는
    /// 거대하게 펴지는 위조 폭탄 차단). RegistryCore는 zlib을 두지 않으므로 inflate를 주입받으며, 미제공 시
    /// deflate 엔트리는 **fail-closed**로 거부한다(stored 전용 아카이브/픽스처는 inflate 없이 검증 가능).
    public static func validate(_ bytes: [UInt8], limits: ArchiveLimits = .default,
                                inflate: ZipInflate = { _, _ in throw ArchiveValidationError.deflateInflateUnavailable }) throws -> ValidatedArchive {
        // 0. 전체 바이트 캡(파싱 전).
        guard bytes.count <= limits.maxArchiveBytes else {
            throw ArchiveValidationError.archiveTooLarge(bytes.count)
        }
        // 1. 중앙 디렉터리 파싱(무압축해제).
        let directory: ZipDirectory
        do {
            directory = try ZipReader.readCentralDirectory(bytes)
        } catch let error as ZipReaderError {
            throw ArchiveValidationError.malformedZip(error)
        }
        let entries = directory.entries
        let cdOffset = directory.centralDirectoryOffset
        // 2. 파일 개수.
        guard entries.count <= limits.maxFileCount else {
            throw ArchiveValidationError.tooManyFiles(entries.count)
        }
        // 3. 엔트리별 검사 + 누적.
        var seen = Set<String>()
        var seenFolded = Set<String>()   // 대소문자 무시 충돌(클라이언트 FS가 case-fold) 차단.
        var entryRanges: [(start: Int, end: Int)] = []   // [LFH, dataEnd) — 엔트리 간 겹침 검사용.
        var totalUncompressed = 0
        var totalCompressed = 0
        for entry in entries {
            try checkPath(entry.path)
            // 디렉터리(trailing `/`)와 동명 파일은 추출 시 같은 경로로 정규화되므로 trailing slash를 벗기고,
            // **Unicode 정규화(NFC)** 후 키로 중복을 본다(`Sources` 파일 + `Sources/` 디렉터리, 그리고 NFC/NFD
            // 별칭이 정규화-둔감 FS에서 충돌하는 것까지 거부). 대소문자 무시도 동일 정규화 키로.
            let dedupKey = normalizedDedupKey(entry.path)
            guard seen.insert(dedupKey).inserted else {
                throw ArchiveValidationError.duplicateEntry(entry.path)
            }
            guard seenFolded.insert(dedupKey.lowercased()).inserted else {
                throw ArchiveValidationError.caseInsensitiveDuplicate(entry.path)
            }
            guard !entry.isEncrypted else { throw ArchiveValidationError.encryptedEntry(entry.path) }
            // data descriptor(GP bit 3) 엔트리 거부 — descriptor 바이트가 range coverage의 빈틈으로 보이고,
            // SwiftPM `swift package archive-source`는 bit 3를 쓰지 않는다(GP flags=0).
            guard (entry.generalPurposeFlags & 0x0008) == 0 else {
                throw ArchiveValidationError.dataDescriptorUnsupported(entry.path)
            }
            try checkFileType(entry)
            // 모든 엔트리에 대해: CD 이름 == local header 이름이고(extractor 독립적 Zip Slip/symlink 보장),
            // local 데이터가 버퍼 안 + **CD를 침범하지 않음**을 검사한다(잘림/손상/오버랩 아카이브 거부).
            let dataRange: Range<Int>
            do {
                dataRange = try ZipReader.localDataBounds(from: bytes, entry: entry)
            } catch let error as ZipReaderError {
                throw ArchiveValidationError.malformedZip(error)
            }
            guard dataRange.upperBound <= cdOffset else {
                throw ArchiveValidationError.malformedZip(.malformedCentralDirectory)
            }
            entryRanges.append((start: Int(clamping: entry.localHeaderOffset), end: dataRange.upperBound))

            if entry.isDirectory {
                // 디렉터리 엔트리는 페이로드가 없어야 한다(크기 0 + stored). method 8 + 큰 선언 크기로 bomb
                // 한도를 우회하려는 디렉터리 위장은 거부한다.
                guard entry.compressionMethod == 0, entry.compressedSize == 0, entry.uncompressedSize == 0 else {
                    throw ArchiveValidationError.storedSizeMismatch(entry.path)
                }
                continue
            }

            guard entry.compressionMethod == 0 || entry.compressionMethod == 8 else {
                throw ArchiveValidationError.unsupportedCompressionMethod(method: entry.compressionMethod, entry: entry.path)
            }
            if entry.compressionMethod == 0 {
                guard entry.compressedSize == entry.uncompressedSize else {
                    throw ArchiveValidationError.storedSizeMismatch(entry.path)
                }
                // stored 엔트리는 실제 바이트를 보유하므로 CRC를 검증한다(손상 + stale CRC 아카이브 거부).
                guard CRC32.checksum(bytes[dataRange]) == entry.crc32 else {
                    throw ArchiveValidationError.crcMismatch(entry.path)
                }
            } else if entry.compressedSize == 0, entry.uncompressedSize > 0 {
                // deflate인데 압축 페이로드가 없음 → 추출 불가(비율 floor 미만으로 통과하는 것을 차단).
                throw ArchiveValidationError.emptyDeflatePayload(entry.path)
            }
            let uncompressed = Int(clamping: entry.uncompressedSize)
            let compressed = Int(clamping: entry.compressedSize)
            guard uncompressed <= limits.maxFileUncompressedBytes else {
                throw ArchiveValidationError.fileTooLarge(entry: entry.path, size: uncompressed)
            }
            // **per-entry** 압축비(상대 zip-bomb): 작은 압축으로 큰 비압축을 선언하는 단일 엔트리는 aggregate
            // floor와 무관하게 차단한다(우회 방지). 비압축이 사소(≤floor)하면 생략(작은 파일 오탐 방지).
            if entry.compressionMethod == 8, uncompressed > limits.minRatioCheckCompressedBytes {
                let ratio = compressed > 0 ? Double(uncompressed) / Double(compressed) : .infinity
                guard ratio <= limits.maxCompressionRatio else {
                    throw ArchiveValidationError.compressionRatioExceeded(ratio)
                }
            }
            if entry.compressionMethod == 8 {
                // 실제 스트림을 선언 크기 상한으로 풀어 size+CRC가 메타데이터와 일치하는지 검증(위조 폭탄 차단).
                // inflate가 던지는 구체 오류(손상 deflate·zlib cap-abort)는 ArchiveValidationError로 변환해
                // 호출자가 422로 매핑하게 한다(fail-closed default의 ArchiveValidationError는 그대로 전파).
                let output: [UInt8]
                do {
                    output = try inflate(bytes[dataRange], uncompressed)
                } catch let error as ArchiveValidationError {
                    throw error
                } catch {
                    throw ArchiveValidationError.deflateVerificationFailed(entry.path)
                }
                guard output.count == uncompressed, CRC32.checksum(output) == entry.crc32 else {
                    throw ArchiveValidationError.deflateVerificationFailed(entry.path)
                }
            }
            let (newTotal, overflow) = totalUncompressed.addingReportingOverflow(uncompressed)
            guard !overflow, newTotal <= limits.maxUncompressedTotalBytes else {
                throw ArchiveValidationError.uncompressedTooLarge(total: overflow ? .max : newTotal)
            }
            totalUncompressed = newTotal
            let (newComp, compOverflow) = totalCompressed.addingReportingOverflow(compressed)
            guard !compOverflow else { throw ArchiveValidationError.compressionRatioExceeded(.infinity) }
            totalCompressed = newComp
        }
        // 엔트리 범위가 [0, cdOffset)를 빈틈·겹침 없이 타일링하는지 검사(겹침=bomb 이중계산, 빈틈=CD 미참조
        // 숨은 엔트리). 그리고 파일/디렉터리 경로 네임스페이스 충돌 거부(ancestor 경로가 파일과 충돌 포함).
        try checkRangeCoverage(entryRanges, dataRegionEnd: cdOffset)
        try checkPathCollisions(entries)

        // 4. 압축비(상대 zip-bomb) — 압축 합이 floor 이상일 때만.
        if totalCompressed >= limits.minRatioCheckCompressedBytes {
            let ratio = Double(totalUncompressed) / Double(totalCompressed)
            guard ratio <= limits.maxCompressionRatio else {
                throw ArchiveValidationError.compressionRatioExceeded(ratio)
            }
        } else if totalCompressed == 0, totalUncompressed > 0 {
            // 압축 0인데 비압축 > 0 → 의심스러운 구조.
            throw ArchiveValidationError.compressionRatioExceeded(.infinity)
        }
        return ValidatedArchive(entries: entries, totalUncompressed: totalUncompressed, totalCompressed: totalCompressed)
    }

    /// 경로 이탈(Zip Slip) 검사: NUL·백슬래시·절대경로·드라이브 문자·`..` 컴포넌트를 거부한다.
    static func checkPath(_ path: String) throws {
        guard !path.isEmpty else { throw ArchiveValidationError.pathTraversal(path) }
        guard !path.contains("\0"), !path.contains("\\") else { throw ArchiveValidationError.pathTraversal(path) }
        guard !path.hasPrefix("/") else { throw ArchiveValidationError.pathTraversal(path) }   // 절대경로/UNC(leading //)
        // 윈도우 드라이브 접두(C:).
        let scalars = Array(path.unicodeScalars)
        if scalars.count >= 2, scalars[1] == ":",
           (("A"..."Z").contains(scalars[0]) || ("a"..."z").contains(scalars[0])) {
            throw ArchiveValidationError.pathTraversal(path)
        }
        // `..`(상위) · `.`(현재) · 내부 빈 컴포넌트(`//`)는 정규화 시 별칭/이탈을 만든다 — 거부한다. 끝의 빈
        // 컴포넌트(디렉터리 trailing `/`)만 허용한다(절대경로 leading `/`는 위에서 이미 거부).
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        for (index, component) in components.enumerated() {
            if component == ".." || component == "." {
                throw ArchiveValidationError.pathTraversal(path)
            }
            if component.isEmpty, index != components.count - 1 {
                throw ArchiveValidationError.pathTraversal(path)
            }
        }
    }

    /// 심볼릭 링크/특수 파일 거부. 외부 속성 상위 16비트(Unix mode)가 **설정돼 있으면 host 바이트와 무관하게**
    /// S_IFMT를 검사한다 — 악성 zip이 made-by host를 0(MS-DOS)으로 위장해도 libarchive/bsdtar/ditto 등은 mode를
    /// 따라 symlink/특수파일을 만들기 때문이다. regular(0x8000)·directory(0x4000)만 허용하고, mode 미설정(0)은
    /// 통과한다(진짜 MS-DOS 엔트리는 상위 16비트가 0 — MS-DOS 속성은 하위 16비트).
    static func checkFileType(_ entry: ZipEntry) throws {
        let format = entry.unixMode & 0xF000   // S_IFMT(퍼미션 비트 제외)
        // 타입 비트 미설정(0 — 퍼미션만 기록하는 zip 생성기, 예: Python zipfile)·regular·directory는 허용하고,
        // symlink/block/char/fifo/socket 등 명시적 특수 타입만 거부한다.
        guard format == 0 || format == 0x8000 || format == 0x4000 else {
            throw ArchiveValidationError.symlinkEntry(entry.path)
        }
        // mode 타입은 경로 형태와 정합해야 한다 — S_IFDIR은 trailing-slash 경로와만, S_IFREG는 비-디렉터리
        // 경로와만 쓰일 수 있다(클라이언트가 외부 속성을 따라 파일/디렉터리를 다르게 추출하는 위장 차단).
        if format == 0x4000, !entry.isDirectory {
            throw ArchiveValidationError.fileTypeMismatch(entry.path)
        }
        if format == 0x8000, entry.isDirectory {
            throw ArchiveValidationError.fileTypeMismatch(entry.path)
        }
        // MS-DOS 디렉터리 속성(외부 속성 하위 16비트의 0x10)이 비-디렉터리 경로에 설정된 위장도 거부한다
        // (FAT/MS-DOS zip — Unix mode가 없어도 DOS 디렉터리 비트로 클라이언트가 디렉터리로 추출할 수 있음).
        if (entry.externalAttributes & 0x10) != 0, !entry.isDirectory {
            throw ArchiveValidationError.fileTypeMismatch(entry.path)
        }
    }

    /// 엔트리들의 [LFH, dataEnd) 범위가 `[0, dataRegionEnd)`를 **빈틈·겹침 없이 정확히 타일링**하는지 검사한다.
    /// 겹침은 압축비 합산을 이중계산해 bomb 검사를 무력화하고, 빈틈(gap)에는 CD가 참조하지 않는 숨은 local
    /// 헤더(Zip Slip/symlink 경로)가 들어가 CD-only 검증을 우회할 수 있다 — 소스 아카이브는 둘 다 거부한다.
    static func checkRangeCoverage(_ ranges: [(start: Int, end: Int)], dataRegionEnd: Int) throws {
        var cursor = 0
        for range in ranges.sorted(by: { $0.start < $1.start }) {
            guard range.start == cursor else {
                throw ArchiveValidationError.overlappingEntries("offset \(range.start)(기대 \(cursor))")
            }
            cursor = range.end
        }
        guard cursor == dataRegionEnd else {
            throw ArchiveValidationError.overlappingEntries("CD 직전 빈틈 at \(cursor)")
        }
    }

    /// 같은 경로가 파일과 디렉터리로 동시에 쓰이는지 검사한다(case-fold). 명시적 디렉터리 엔트리가 없어도
    /// 파일의 ancestor 경로가 다른 파일과 충돌하면(예: 파일 `Sources` + 파일 `Sources/Foo.swift`) 추출 시
    /// `Sources`가 파일이자 디렉터리여야 하므로 클라이언트마다 다르게 실패한다 — 거부한다.
    static func checkPathCollisions(_ entries: [ZipEntry]) throws {
        var files = Set<String>()         // NFC+case-folded 파일 경로
        var directories = Set<String>()   // NFC+case-folded 디렉터리 경로(명시 엔트리 + 모든 ancestor)
        for entry in entries {
            let path = entry.path.precomposedStringWithCanonicalMapping
            if path.hasSuffix("/") {
                let directory = String(path.dropLast()).lowercased()
                if !directory.isEmpty { directories.insert(directory) }
            } else {
                files.insert(path.lowercased())
            }
            let components = path.split(separator: "/", omittingEmptySubsequences: true)
            var prefix = ""
            for component in components.dropLast() {
                prefix = prefix.isEmpty ? String(component) : prefix + "/" + component
                directories.insert(prefix.lowercased())
            }
        }
        if let clash = files.first(where: { directories.contains($0) }) {
            throw ArchiveValidationError.pathCollision(clash)
        }
    }

    /// 중복/충돌 검사용 키: 경로를 **NFC 정규화**하고 trailing slash를 벗긴다(정규화-둔감 FS에서 NFC/NFD
    /// 별칭과 파일/디렉터리 동명이 충돌하는 것을 차단).
    static func normalizedDedupKey(_ path: String) -> String {
        let normalized = path.precomposedStringWithCanonicalMapping
        return normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
    }
}
