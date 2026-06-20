import Foundation

/// 신뢰할 수 없는 ZIP 아카이브의 **중앙 디렉터리(central directory)** 만 읽는 순수 파서. 바이트를 절대
/// **압축 해제하지 않는다**(zip-bomb 벡터 차단) — EOCD + central directory header의 고정 레이아웃만
/// bounds-check하며 디코드한다. 데이터 디스크립터(GP bit 3) 엔트리는 local header의 크기/CRC가 0이므로
/// **권위 있는 central directory**를 읽는다. zip64·multi-disk·암호화 등은 상위 검증기가 거부한다.
public struct ZipEntry: Sendable, Equatable {
    public let path: String
    public let compressionMethod: UInt16   // 0 = stored, 8 = deflate (그 외는 검증기가 거부)
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let crc32: UInt32
    public let generalPurposeFlags: UInt16
    public let madeByHost: UInt8           // version-made-by 상위 바이트(3 = Unix; 외부 속성=Unix mode일 때만)
    public let externalAttributes: UInt32
    public let localHeaderOffset: UInt64

    public init(path: String, compressionMethod: UInt16, compressedSize: UInt64, uncompressedSize: UInt64,
                crc32: UInt32, generalPurposeFlags: UInt16, madeByHost: UInt8, externalAttributes: UInt32,
                localHeaderOffset: UInt64) {
        self.path = path
        self.compressionMethod = compressionMethod
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.crc32 = crc32
        self.generalPurposeFlags = generalPurposeFlags
        self.madeByHost = madeByHost
        self.externalAttributes = externalAttributes
        self.localHeaderOffset = localHeaderOffset
    }

    /// 디렉터리 엔트리(이름이 `/`로 끝남).
    public var isDirectory: Bool { path.hasSuffix("/") }
    /// 암호화 — GP bit 0(traditional) 또는 bit 6(strong encryption). 둘 다 추출 시 복호가 필요하므로 거부 대상.
    public var isEncrypted: Bool { (generalPurposeFlags & 0x0041) != 0 }
    /// 파일명이 UTF-8(GP bit 11).
    public var filenameDeclaredUTF8: Bool { (generalPurposeFlags & 0x0800) != 0 }
    /// 외부 속성 상위 16비트의 Unix st_mode(`madeByHost == 3`일 때만 의미 있음).
    public var unixMode: UInt16 { UInt16((externalAttributes >> 16) & 0xFFFF) }
}

/// ``ZipReader`` 파싱 실패 사유(구조적 결함 — 상위 검증기가 problem+json 422로 매핑).
public enum ZipReaderError: Error, Equatable, Sendable, CustomStringConvertible {
    case noEndOfCentralDirectory
    case multiDisk
    case zip64Unsupported
    case malformedCentralDirectory
    case filenameNotUTF8

    public var description: String {
        switch self {
        case .noEndOfCentralDirectory: return "ZIP End-Of-Central-Directory 레코드를 찾을 수 없습니다."
        case .multiDisk: return "다중 디스크 ZIP은 지원하지 않습니다."
        case .zip64Unsupported: return "ZIP64 아카이브는 지원하지 않습니다(fail-closed)."
        case .malformedCentralDirectory: return "ZIP central directory가 손상되었거나 범위를 벗어났습니다."
        case .filenameNotUTF8: return "ZIP 엔트리 파일명이 유효한 UTF-8이 아닙니다."
        }
    }
}

/// 파싱된 중앙 디렉터리: 엔트리 목록 + CD가 시작하는 오프셋(엔트리 데이터가 CD를 침범하지 않는지 검사용).
public struct ZipDirectory: Sendable {
    public let entries: [ZipEntry]
    public let centralDirectoryOffset: Int
}

/// deflate 스트림을 푸는 클로저. **계약**: 누적 출력이 `maxOutputBytes`를 초과하는 순간 즉시 중단·throw 한다
/// (전부 푼 뒤 반환 금지 — streaming hard cap). RegistryCore는 압축 해제 구현을 두지 않으므로(zlib는
/// RegistryAPI), 검증기·추출기가 이 클로저를 주입받아 deflate 엔트리를 풀어 size/CRC를 검증한다.
public typealias ZipInflate = @Sendable (_ deflated: ArraySlice<UInt8>, _ maxOutputBytes: Int) throws -> [UInt8]

/// 신뢰할 수 없는 zip 바이트에서 중앙 디렉터리 엔트리를 읽는다(무압축해제, 전수 bounds-check).
public enum ZipReader {
    private static let cdhSignature: UInt32 = 0x0201_4b50   // PK\x01\x02
    private static let eocd64LocatorSig: UInt32 = 0x0706_4b50

    private static func le16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }
    private static func le32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }

    /// 중앙 디렉터리 엔트리와 CD 시작 오프셋을 반환한다. 모든 오프셋/길이는 버퍼 범위에 대해 검사하며,
    /// 어떤 trapping subscript도 사용하지 않는다(미신뢰 입력 안전).
    public static func readCentralDirectory(_ bytes: [UInt8]) throws -> ZipDirectory {
        let n = bytes.count
        guard n >= 22 else { throw ZipReaderError.noEndOfCentralDirectory }

        // 1. EOCD 탐색: 끝에서 최대 (22 + 65535)바이트 안에서 시그니처를 역방향 스캔하되, **comment 길이가
        //    정확히 EOF에 닿는** 마지막 EOCD를 선택한다(comment 안에 심어진 가짜 EOCD에 저항).
        let maxBack = min(n, 22 + 0xFFFF)
        let searchFloor = n - maxBack
        var eocd: Int? = nil
        var i = n - 22
        while i >= searchFloor {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                let commentLen = Int(le16(bytes, i + 20))
                if i + 22 + commentLen == n { eocd = i; break }
            }
            i -= 1
        }
        guard let eocd else { throw ZipReaderError.noEndOfCentralDirectory }

        // 2. EOCD 필드(eocd ≤ n-22 이므로 eocd+20까지 읽기 안전).
        let diskNumber = le16(bytes, eocd + 4)
        let cdStartDisk = le16(bytes, eocd + 6)
        let entriesThisDisk = le16(bytes, eocd + 8)
        let totalEntries = le16(bytes, eocd + 10)
        let cdSize = le32(bytes, eocd + 12)
        let cdOffset = le32(bytes, eocd + 16)

        guard diskNumber == 0, cdStartDisk == 0, entriesThisDisk == totalEntries else {
            throw ZipReaderError.multiDisk
        }
        // zip64 sentinel 또는 EOCD64 locator → fail-closed(0xFFFFFFFF 크기를 32비트로 오독 방지).
        if totalEntries == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            throw ZipReaderError.zip64Unsupported
        }
        if eocd >= 20, le32(bytes, eocd - 20) == eocd64LocatorSig {
            throw ZipReaderError.zip64Unsupported
        }

        // 3. CD 범위 검사.
        let cdStart = Int(cdOffset)
        let cdEnd = cdStart + Int(cdSize)
        guard cdStart >= 0, cdStart <= cdEnd, cdEnd <= eocd else {
            throw ZipReaderError.malformedCentralDirectory
        }

        // 4. 정확히 totalEntries개의 central directory header를 순회한다(각 46바이트 고정 + name/extra/comment).
        var entries: [ZipEntry] = []
        entries.reserveCapacity(Int(totalEntries))
        var p = cdStart
        for _ in 0..<Int(totalEntries) {
            guard p + 46 <= cdEnd, le32(bytes, p) == cdhSignature else {
                throw ZipReaderError.malformedCentralDirectory
            }
            let versionMadeBy = le16(bytes, p + 4)
            let flags = le16(bytes, p + 8)
            let method = le16(bytes, p + 10)
            let crc = le32(bytes, p + 16)
            let compSize = le32(bytes, p + 20)
            let uncompSize = le32(bytes, p + 24)
            let nameLen = Int(le16(bytes, p + 28))
            let extraLen = Int(le16(bytes, p + 30))
            let commentLen = Int(le16(bytes, p + 32))
            let extAttrs = le32(bytes, p + 38)
            let localOffset = le32(bytes, p + 42)

            let nameStart = p + 46
            let nameEnd = nameStart + nameLen
            // name/extra/comment가 모두 CD 범위 안에 있어야 한다.
            guard nameEnd <= cdEnd, nameEnd + extraLen + commentLen <= cdEnd else {
                throw ZipReaderError.malformedCentralDirectory
            }
            guard let name = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) else {
                throw ZipReaderError.filenameNotUTF8
            }
            entries.append(ZipEntry(
                path: name,
                compressionMethod: method,
                compressedSize: UInt64(compSize),
                uncompressedSize: UInt64(uncompSize),
                crc32: crc,
                generalPurposeFlags: flags,
                madeByHost: UInt8((versionMadeBy >> 8) & 0xFF),
                externalAttributes: extAttrs,
                localHeaderOffset: UInt64(localOffset)
            ))
            p = nameEnd + extraLen + commentLen
        }
        // 선언된 CD 크기를 정확히 소진해야 한다(count/size 불일치 거부).
        guard p == cdEnd else { throw ZipReaderError.malformedCentralDirectory }
        return ZipDirectory(entries: entries, centralDirectoryOffset: cdStart)
    }

    /// 엔트리의 압축 데이터가 차지하는 바이트 범위 `[start, end)`를 반환한다. LFH 시그니처를 확인하고,
    /// **local header 파일명이 CD와 일치**하는지 대조하며(검증한 이름 == 추출되는 이름), 데이터가 버퍼 범위
    /// 안에 있는지 bounds-check한다. local header의 name/extra 길이는 CD와 다를 수 있으므로 별도로 읽는다.
    /// 무압축해제 — 범위만 돌려준다(CD 비침범 검사는 ``ArchiveValidator``가 cdOffset과 대조해 수행).
    public static func localDataBounds(from bytes: [UInt8], entry: ZipEntry) throws -> Range<Int> {
        let lfhSignature: UInt32 = 0x0403_4b50   // PK\x03\x04
        let n = bytes.count
        let offset = Int(clamping: entry.localHeaderOffset)
        guard offset >= 0, offset + 30 <= n, le32(bytes, offset) == lfhSignature else {
            throw ZipReaderError.malformedCentralDirectory
        }
        let nameLen = Int(le16(bytes, offset + 26))
        let extraLen = Int(le16(bytes, offset + 28))
        let nameEnd = offset + 30 + nameLen
        guard nameEnd <= n,
              let localName = String(bytes: bytes[(offset + 30)..<nameEnd], encoding: .utf8),
              localName == entry.path else {
            throw ZipReaderError.malformedCentralDirectory
        }
        // local header의 추출 메타데이터(flags·method, 그리고 data-descriptor가 아니면 crc/sizes)도 CD와
        // 일치해야 한다 — extractor(unzip 등)는 LFH 값을 따르므로, CD는 clear인데 LFH가 bit0(암호화)/bit3
        // (data-descriptor)를 켜거나, CD는 stored인데 LFH는 deflate인 위장을 차단한다.
        let lfhFlags = le16(bytes, offset + 6)
        guard lfhFlags == entry.generalPurposeFlags,
              le16(bytes, offset + 8) == entry.compressionMethod else {
            throw ZipReaderError.malformedCentralDirectory
        }
        if lfhFlags & 0x0008 == 0 {   // GP bit 3(data descriptor) 아니면 crc/size 비교.
            guard UInt64(le32(bytes, offset + 18)) == entry.compressedSize,
                  UInt64(le32(bytes, offset + 22)) == entry.uncompressedSize,
                  le32(bytes, offset + 14) == entry.crc32 else {
                throw ZipReaderError.malformedCentralDirectory
            }
        }
        let dataStart = nameEnd + extraLen
        let dataEnd = dataStart + Int(clamping: entry.compressedSize)
        guard dataStart <= dataEnd, dataEnd <= n else {
            throw ZipReaderError.malformedCentralDirectory
        }
        return dataStart..<dataEnd
    }

    /// 엔트리의 압축 데이터 슬라이스(무압축해제). ``localDataBounds``로 검증·계산한 범위를 슬라이스한다.
    public static func localFileData(from bytes: [UInt8], entry: ZipEntry) throws -> ArraySlice<UInt8> {
        bytes[try localDataBounds(from: bytes, entry: entry)]
    }
}
