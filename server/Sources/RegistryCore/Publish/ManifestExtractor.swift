import Foundation

/// 아카이브에서 추출한 단일 매니페스트. ``ManifestDocument`` 생성 입력과 1:1 대응한다(불변식 검증은
/// 영속 시점의 ``ManifestDocument`` throwing-init이 수행 — 추출기는 후보 콘텐츠만 기록).
public struct ExtractedManifest: Sendable, Equatable {
    public let filename: String            // "Package.swift" 또는 "Package@swift-5.9.swift"
    public let content: String             // UTF-8 원문
    public let swiftToolsVersion: String?  // 기본은 nil, 버전별은 본문 첫 줄 선언 토큰(verbatim)
    public let isDefault: Bool
}

/// 추출된 패키지 매니페스트 묶음(기본 Package.swift + 버전별 Package@swift-N.swift들).
public struct ExtractedPackage: Sendable, Equatable {
    public let defaultManifest: ExtractedManifest
    public let versionedManifests: [ExtractedManifest]
    public var resolvedDocument: String? = nil
}

/// 매니페스트 추출 실패 사유(API edge에서 422로 매핑).
public enum ManifestExtractionError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingManifest                 // root-level Package.swift 없음
    case missingToolsDirective(String)   // 기본 Package.swift에 // swift-tools-version 선언 없음
    case manifestNotUTF8(String)
    case emptyManifest(String)
    case manifestTooLarge(String)        // 단일 매니페스트가 ceiling 초과
    case manifestMetadataMismatch(String) // inflate 결과가 ZIP 메타데이터(크기/CRC)와 불일치
    case tooManyManifests(Int)           // 버전별 매니페스트 개수 초과
    case manifestsTooLarge(Int)          // 매니페스트 총 선언 크기 초과
    case duplicateManifestVersion(String) // 같은 tools-version으로 해석되는 버전별 매니페스트 중복
    case deflateNotSupported(String)     // deflate 엔트리인데 inflate 클로저 미제공
    case manifestInvariant(String)       // 영속 불변식 위반(파일명↔tools-version↔본문 불일치 등) — 저장 전 거부

    public var description: String {
        switch self {
        case .missingManifest: return "아카이브 루트에 Package.swift가 없습니다."
        case .missingToolsDirective(let f): return "기본 매니페스트에 // swift-tools-version 선언이 없습니다: '\(f)'"
        case .manifestNotUTF8(let f): return "매니페스트가 UTF-8이 아닙니다: '\(f)'"
        case .emptyManifest(let f): return "매니페스트 본문이 비어 있습니다: '\(f)'"
        case .manifestTooLarge(let f): return "매니페스트가 ceiling을 초과했습니다: '\(f)'"
        case .manifestMetadataMismatch(let f): return "매니페스트 압축 해제 결과가 ZIP 메타데이터(크기/CRC)와 일치하지 않습니다: '\(f)'"
        case .tooManyManifests(let n): return "버전별 매니페스트 개수 한도 초과(\(n))."
        case .manifestsTooLarge(let n): return "매니페스트 총 크기 한도 초과(\(n) bytes)."
        case .duplicateManifestVersion(let v): return "같은 tools-version으로 해석되는 버전별 매니페스트가 중복됩니다: '\(v)'"
        case .deflateNotSupported(let f): return "deflate 매니페스트를 해제할 inflate가 제공되지 않았습니다: '\(f)'"
        case .manifestInvariant(let reason): return "매니페스트가 영속 불변식을 위반합니다: \(reason)"
        }
    }
}

/// 검증된 아카이브(``ValidatedArchive``)에서 루트의 `Package.swift`와 버전별 `Package@swift-N.swift`를
/// 추출한다. stored(method 0) 엔트리는 직접 디코드하고, deflate(method 8)는 **주입된 `inflate`**로 해제한다
/// (RegistryCore는 압축 해제 코드를 두지 않는다 — 실제 inflate는 RegistryAPI가 zlib로 제공; stored 픽스처는
/// inflate 없이 테스트 가능). `ManifestDocument.isRecognizedFilename`을 재사용해 추출기와 엔티티가 매니페스트
/// 파일명 규칙에 합의한다.
public enum ManifestExtractor {
    /// 매니페스트 압축 해제 출력 상한(매니페스트는 작다 — CD가 선언한 크기와 무관하게 절대 상한을 둬, 비순응
    /// inflate라도 과대 할당하지 못하게 한다). stored·deflate 모두에 적용.
    public static let manifestSizeCeiling = 4 * 1024 * 1024
    /// 버전별 매니페스트(Package@swift-N.swift) 최대 개수(실재하는 Swift 버전 수는 수십 개).
    public static let maxVersionedManifestCount = 64
    /// 모든 매니페스트 선언 크기 합의 상한(소량 publish가 대량 매니페스트로 메모리/저장 폭증 방지).
    public static let maxTotalManifestBytes = 16 * 1024 * 1024

    /// deflate 엔트리 압축 해제 클로저(공유 ``ZipInflate``). **계약**: 누적 출력이 `maxOutputBytes`를 초과하는
    /// 순간 즉시 중단·throw 한다(streaming 조기-중단 상한).
    public typealias Inflate = ZipInflate

    public static func extract(
        from archive: ValidatedArchive,
        bytes: [UInt8],
        inflate: Inflate = { _, _ in throw ManifestExtractionError.deflateNotSupported("(no inflate provided)") }
    ) throws -> ExtractedPackage {
        // `swift package archive-source`는 콘텐츠를 단일 최상위 디렉터리(예: `MyPkg/`)로 감싼다 — 매니페스트는
        // 그 **패키지 루트** 바로 아래에 있다. 루트 prefix를 찾아 그 아래의 Package.swift만 인식한다(루트에
        // 직접 둔 아카이브는 prefix "").
        let prefix = packageRootPrefix(archive.entries)
        var defaultEntry: (entry: ZipEntry, basename: String)?
        var versionedEntries: [(entry: ZipEntry, basename: String)] = []
        for entry in archive.entries where !entry.isDirectory {
            guard let basename = manifestBasename(entry.path, prefix: prefix) else { continue }
            if ManifestDocument.isRecognizedFilename(basename, isDefault: true) {
                defaultEntry = (entry, basename)
            } else if ManifestDocument.isRecognizedFilename(basename, isDefault: false) {
                versionedEntries.append((entry, basename))
            }
        }
        guard let defaultEntry else { throw ManifestExtractionError.missingManifest }
        // 매니페스트 개수·총 선언 크기 캡(대량 버전별 매니페스트로 메모리/저장 폭증 방지).
        guard versionedEntries.count <= Self.maxVersionedManifestCount else {
            throw ManifestExtractionError.tooManyManifests(versionedEntries.count)
        }
        let totalDeclared = ([defaultEntry.entry] + versionedEntries.map(\.entry))
            .reduce(0) { $0 + Int(clamping: $1.uncompressedSize) }
        guard totalDeclared <= Self.maxTotalManifestBytes else {
            throw ManifestExtractionError.manifestsTooLarge(totalDeclared)
        }

        let defaultManifest = try decode(defaultEntry.entry, basename: defaultEntry.basename, bytes: bytes, isDefault: true, inflate: inflate)
        let versioned = try versionedEntries.map { try decode($0.entry, basename: $0.basename, bytes: bytes, isDefault: false, inflate: inflate) }
        // 파일명은 달라도 같은 tools-version으로 해석되는 버전별 매니페스트(예: Package@swift-5 / Package@swift-5.0
        // 둘 다 5.0)는 영속 시 (release, swift_tools_version) 유니크를 위반한다 — 추출 단계에서 422로 거부.
        var seenVersions = Set<SwiftToolsVersion>()
        for manifest in versioned {
            guard let token = manifest.swiftToolsVersion, let version = try? SwiftToolsVersion(token) else { continue }
            guard seenVersions.insert(version).inserted else {
                throw ManifestExtractionError.duplicateManifestVersion(token)
            }
        }
        // 영속 불변식(파일명↔tools-version↔본문 일치 등)을 **저장 전에** 검증한다 — 추출기는 후보를 기록하지만
        // ManifestDocument의 throwing-init이 권위 있는 불변식을 강제하므로, 그것을 발행 경로의 put 이후가 아니라
        // 여기서 미리 적용해 위반을 500이 아닌 422로(아카이브 저장 전에) 거른다.
        for manifest in [defaultManifest] + versioned {
            do {
                try ManifestDocument.validateInvariants(
                    swiftToolsVersion: manifest.swiftToolsVersion, filename: manifest.filename,
                    content: manifest.content, isDefault: manifest.isDefault)
            } catch let error as ManifestDocumentError {
                throw ManifestExtractionError.manifestInvariant(error.description)
            }
        }
        var result = ExtractedPackage(defaultManifest: defaultManifest, versionedManifests: versioned)
        if let entry = archive.entries.first(where: { !$0.isDirectory && $0.path == prefix + "Package.resolved" }),
           entry.uncompressedSize <= 1_048_576 {
            // Resolved information is optional. A malformed lockfile is recorded by the scan job,
            // never guessed from the package's own identity.
            result.resolvedDocument = try decode(entry, basename: "Package.resolved", bytes: bytes,
                                                 isDefault: false, inflate: inflate).content
        }
        return result
    }

    /// 모든 엔트리가 동일한 단일 최상위 디렉터리 아래에 있으면 그 prefix(`"MyPkg/"`)를, 아니면 `""`(루트에
    /// 직접 둔 아카이브)을 반환한다.
    static func packageRootPrefix(_ entries: [ZipEntry]) -> String {
        var common: Substring?
        for entry in entries {
            guard let slash = entry.path.firstIndex(of: "/") else { return "" }   // 루트에 직접 둔 엔트리 → 단일 래퍼 없음
            let component = entry.path[..<slash]
            if let existing = common {
                if existing != component { return "" }
            } else {
                common = component
            }
        }
        guard let common, !common.isEmpty else { return "" }
        return String(common) + "/"
    }

    /// `path`가 패키지 루트(`prefix`) **바로 아래**의 파일이면 basename을, 아니면 nil(더 깊은 경로의
    /// Package.swift는 매니페스트가 아님)을 반환한다.
    static func manifestBasename(_ path: String, prefix: String) -> String? {
        guard path.hasPrefix(prefix) else { return nil }
        let basename = path.dropFirst(prefix.count)
        guard !basename.isEmpty, !basename.contains("/") else { return nil }
        return String(basename)
    }

    private static func decode(_ entry: ZipEntry, basename: String, bytes: [UInt8], isDefault: Bool, inflate: Inflate) throws -> ExtractedManifest {
        let data = try ZipReader.localFileData(from: bytes, entry: entry)
        let contentBytes: [UInt8]
        switch entry.compressionMethod {
        case 0:
            guard data.count <= Self.manifestSizeCeiling else { throw ManifestExtractionError.manifestTooLarge(entry.path) }
            contentBytes = Array(data)
        case 8:
            // 선언 크기가 ceiling 초과면 inflate 전에 거부(과대 할당 방지).
            guard entry.uncompressedSize <= UInt64(Self.manifestSizeCeiling) else {
                throw ManifestExtractionError.manifestTooLarge(entry.path)
            }
            let declared = Int(clamping: entry.uncompressedSize)
            let output: [UInt8]
            do {
                output = try inflate(data, declared)
            } catch let error as ManifestExtractionError {
                throw error
            } catch {
                throw ManifestExtractionError.manifestMetadataMismatch(entry.path)
            }
            // inflate 결과가 ZIP 메타데이터(선언 크기 + CRC)와 **정확히** 일치해야 한다 — 메타데이터와 다른
            // 매니페스트를 저장·서빙하면 클라이언트 검증/추출이 실패하므로 차단.
            guard output.count == declared, CRC32.checksum(output) == entry.crc32 else {
                throw ManifestExtractionError.manifestMetadataMismatch(entry.path)
            }
            contentBytes = output
        default:
            throw ManifestExtractionError.deflateNotSupported(entry.path)
        }
        guard let content = String(bytes: contentBytes, encoding: .utf8) else {
            throw ManifestExtractionError.manifestNotUTF8(entry.path)
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestExtractionError.emptyManifest(entry.path)
        }
        // 기본 Package.swift도 SwiftPM이 첫 줄 `// swift-tools-version:` 선언을 요구한다(ManifestDocument는
        // 버전별만 강제하므로 여기서 기본도 검증). 토큰 존재만이 아니라 **유효한 선언 버전**(major.minor[.patch],
        // 선행 0 금지)으로 파싱되는지까지 본다 — bare `5`·`01.0` 같은 무효 선언을 저장·서빙하면 클라이언트가 거부.
        if isDefault {
            guard let token = SwiftToolsVersion.declaredToken(inFirstLineOf: content),
                  (try? SwiftToolsVersion(token)) != nil else {
                throw ManifestExtractionError.missingToolsDirective(entry.path)
            }
        }
        // 기본은 nil, 버전별은 본문 첫 줄의 선언 토큰(verbatim) — ManifestDocument가 파일명·선언값 일치를
        // 영속 시점에 검증한다(여기선 기록만; 디렉티브 부재 등은 ManifestDocument init이 422로 거른다).
        let declared = isDefault ? nil : SwiftToolsVersion.declaredToken(inFirstLineOf: content)
        return ExtractedManifest(filename: basename, content: content, swiftToolsVersion: declared, isDefault: isDefault)
    }
}
