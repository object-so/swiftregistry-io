import Foundation
import Testing
@testable import RegistryCore

@Suite struct ManifestExtractorTests {
    private let defaultManifest = "// swift-tools-version:5.9\nimport PackageDescription\n"
    private let versionedManifest = "// swift-tools-version:5.7\nimport PackageDescription\n"

    private func validated(_ files: [(name: String, content: [UInt8])]) throws -> (ValidatedArchive, [UInt8]) {
        let zip = ZipArchive.make(files: files)
        return (try ArchiveValidator.validate(zip), zip)
    }

    @Test func preservesRootResolvedDocumentWithoutTreatingItAsSwiftManifest() throws {
        let resolved = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio","state":{"version":"2.0.0"}}],"version":2}"#
        let (archive, bytes) = try validated([
            ("MyPkg/Package.swift", Array(defaultManifest.utf8)),
            ("MyPkg/Package.resolved", Array(resolved.utf8)),
            ("MyPkg/Examples/Demo/Package.resolved", Array("{}".utf8)),
        ])
        let package = try ManifestExtractor.extract(from: archive, bytes: bytes)
        #expect(package.resolvedDocument == resolved)
        #expect(package.versionedManifests.isEmpty)
        #expect(try OSVDependencies.parse(package.resolvedDocument!).count == 1)
    }

    @Test func extractsDefaultManifest() throws {
        let (archive, bytes) = try validated([
            ("Package.swift", Array(defaultManifest.utf8)),
            ("Sources/example/Example.swift", Array("public struct Example {}\n".utf8)),
        ])
        let package = try ManifestExtractor.extract(from: archive, bytes: bytes)
        #expect(package.defaultManifest.filename == "Package.swift")
        #expect(package.defaultManifest.content == defaultManifest)
        #expect(package.defaultManifest.isDefault)
        #expect(package.defaultManifest.swiftToolsVersion == nil)
        #expect(package.versionedManifests.isEmpty)
    }

    @Test func extractsVersionedManifestWithDeclaredToken() throws {
        let (archive, bytes) = try validated([
            ("Package.swift", Array(defaultManifest.utf8)),
            ("Package@swift-5.7.swift", Array(versionedManifest.utf8)),
        ])
        let package = try ManifestExtractor.extract(from: archive, bytes: bytes)
        #expect(package.versionedManifests.count == 1)
        let versioned = try #require(package.versionedManifests.first)
        #expect(versioned.filename == "Package@swift-5.7.swift")
        #expect(versioned.isDefault == false)
        #expect(versioned.swiftToolsVersion == "5.7")   // 본문 첫 줄 선언 토큰(verbatim)
    }

    @Test func mismatchedVersionedManifestRejectedBeforePersist() throws {
        // 파일명 토큰(5)과 본문 선언(6.0)이 불일치하는 버전별 매니페스트는 ManifestDocument 영속 불변식을
        // 위반한다 — 추출 단계(저장 전)에서 manifestInvariant로 거부해 put 후 500이 아니라 422가 되게 한다.
        let (archive, bytes) = try validated([
            ("Package.swift", Array(defaultManifest.utf8)),
            ("Package@swift-5.swift", Array("// swift-tools-version:6.0\nimport PackageDescription\n".utf8)),
        ])
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func missingPackageSwiftThrows() throws {
        let (archive, bytes) = try validated([("Sources/example/Example.swift", Array("x\n".utf8))])
        #expect(throws: ManifestExtractionError.missingManifest) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func wrappedTopLevelDirectoryManifestFound() throws {
        // `swift package archive-source`처럼 단일 최상위 디렉터리로 감싼 경우 그 아래 Package.swift를 찾는다.
        let (archive, bytes) = try validated([
            ("MyPkg/Package.swift", Array(defaultManifest.utf8)),
            ("MyPkg/Sources/Demo/Demo.swift", Array("public struct Demo {}\n".utf8)),
        ])
        let package = try ManifestExtractor.extract(from: archive, bytes: bytes)
        #expect(package.defaultManifest.filename == "Package.swift")   // basename(경로 prefix 제거)
        #expect(package.defaultManifest.content == defaultManifest)
    }

    @Test func deeperNestedManifestIgnored() throws {
        // 패키지 루트(MyPkg/)의 Package.swift만 인식하고, 더 깊은 MyPkg/Sub/Package.swift는 무시한다.
        let (archive, bytes) = try validated([
            ("MyPkg/Package.swift", Array(defaultManifest.utf8)),
            ("MyPkg/Sub/Package.swift", Array("// swift-tools-version:9.9\n".utf8)),
        ])
        let package = try ManifestExtractor.extract(from: archive, bytes: bytes)
        #expect(package.defaultManifest.content == defaultManifest)    // 루트의 것
        #expect(package.versionedManifests.isEmpty)                    // 중첩 Package.swift는 매니페스트 아님
    }

    @Test func missingRootManifestThrows() throws {
        // 래퍼 디렉터리 아래에 Package.swift가 없으면 missingManifest.
        let (archive, bytes) = try validated([("MyPkg/Sources/Demo/Demo.swift", Array("x\n".utf8))])
        #expect(throws: ManifestExtractionError.missingManifest) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func deflateManifestUsesInjectedInflate() throws {
        // method 8 매니페스트 — validator는 CD만 보고 통과(비율 OK), extract는 주입된 inflate로 해제.
        let content = Array(defaultManifest.utf8)
        let zip = MinimalZip.build([.init(name: "Package.swift", method: 8, compSize: 20,
                                          uncompSize: UInt32(content.count), crc: CRC32.checksum(content),
                                          data: [UInt8](repeating: 0, count: 20))])
        let inflate: ManifestExtractor.Inflate = { _, _ in content }
        let archive = try ArchiveValidator.validate(zip, inflate: inflate)
        let package = try ManifestExtractor.extract(from: archive, bytes: zip, inflate: inflate)
        #expect(package.defaultManifest.content == defaultManifest)
    }

    @Test func deflateWithoutInflateRejected() throws {
        let content = Array(defaultManifest.utf8)
        let zip = MinimalZip.build([.init(name: "Package.swift", method: 8, compSize: 20,
                                          uncompSize: UInt32(content.count), crc: CRC32.checksum(content),
                                          data: [UInt8](repeating: 0, count: 20))])
        // validate는 inflate 미제공 시 deflate를 fail-closed로 거부.
        #expect(throws: ArchiveValidationError.deflateInflateUnavailable) {
            _ = try ArchiveValidator.validate(zip)
        }
        // inflate 제공 시 validate 통과 — 그러나 extract는 자체 inflate 미제공 시 거부.
        let inflate: ManifestExtractor.Inflate = { _, _ in content }
        let archive = try ArchiveValidator.validate(zip, inflate: inflate)
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: zip)   // extract 기본 inflate = deflateNotSupported
        }
    }

    // MARK: - 회귀(적대적/Codex 리뷰)

    @Test func defaultManifestMissingToolsDirectiveRejected() throws {
        // 기본 Package.swift에 // swift-tools-version 선언이 없으면 거부(클라이언트가 거부할 매니페스트 저장 방지).
        let (archive, bytes) = try validated([("Package.swift", Array("import PackageDescription\n".utf8))])
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func storedManifestExceedingCeilingRejected() throws {
        // stored Package.swift도 매니페스트 ceiling(4MiB)을 적용한다.
        let big = Array("// swift-tools-version:5.9\n".utf8) + [UInt8](repeating: 0x20, count: ManifestExtractor.manifestSizeCeiling)
        let (archive, bytes) = try validated([("Package.swift", big)])
        #expect(throws: ManifestExtractionError.manifestTooLarge("Package.swift")) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func tooManyVersionedManifestsRejected() throws {
        var files: [(name: String, content: [UInt8])] = [("Package.swift", Array(defaultManifest.utf8))]
        for n in 1...(ManifestExtractor.maxVersionedManifestCount + 1) {
            files.append(("Package@swift-\(n).swift", Array("// swift-tools-version:\(n).0\n".utf8)))
        }
        let (archive, bytes) = try validated(files)
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func aggregateManifestSizeRejected() throws {
        // 매니페스트 총 선언 크기가 16MiB 초과 → manifestsTooLarge. ValidatedArchive를 직접 구성해 extract의
        // 선언-크기 기반 캡만 검증한다(validate의 deflate inflate-verify 우회 — 위조 크기로 트립).
        func manifestEntry(_ path: String, _ uncompressed: UInt64) -> ZipEntry {
            ZipEntry(path: path, compressionMethod: 0, compressedSize: uncompressed, uncompressedSize: uncompressed,
                     crc32: 0, generalPurposeFlags: 0, madeByHost: 0, externalAttributes: 0, localHeaderOffset: 0)
        }
        let nineMiB: UInt64 = 9_437_184
        let archive = ValidatedArchive(entries: [
            manifestEntry("Package.swift", 1),
            manifestEntry("Package@swift-5.1.swift", nineMiB),
            manifestEntry("Package@swift-5.2.swift", nineMiB),
        ], totalUncompressed: 0, totalCompressed: 0)
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: [])
        }
    }

    @Test func deflateCrcMismatchRejectedAtValidation() throws {
        // validate가 deflate 출력의 CRC를 CD 메타데이터(0, 잘못됨)와 대조 → 불일치로 거부(메타데이터와 다른
        // 매니페스트/엔트리 저장 방지). validate가 먼저 잡으므로 extract까지 가지 않는다.
        let content = Array(defaultManifest.utf8)
        let zip = MinimalZip.build([.init(name: "Package.swift", method: 8, compSize: 20,
                                          uncompSize: UInt32(content.count), crc: 0,
                                          data: [UInt8](repeating: 0, count: 20))])
        let inflate: ManifestExtractor.Inflate = { _, _ in content }
        #expect(throws: ArchiveValidationError.deflateVerificationFailed("Package.swift")) {
            _ = try ArchiveValidator.validate(zip, inflate: inflate)
        }
    }

    @Test func duplicateDeclaredVersionRejected() throws {
        // Package@swift-5.swift 와 Package@swift-5.0.swift 가 둘 다 5.0 선언 → 중복 버전 거부.
        let (archive, bytes) = try validated([
            ("Package.swift", Array(defaultManifest.utf8)),
            ("Package@swift-5.swift", Array("// swift-tools-version:5.0\n".utf8)),
            ("Package@swift-5.0.swift", Array("// swift-tools-version:5.0\n".utf8)),
        ])
        #expect(throws: ManifestExtractionError.self) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    @Test func defaultManifestInvalidToolsTokenRejected() throws {
        // bare major "5"는 유효한 선언 버전(major.minor[.patch])이 아니다 → 거부.
        let (archive, bytes) = try validated([("Package.swift", Array("// swift-tools-version:5\nimport PackageDescription\n".utf8))])
        #expect(throws: ManifestExtractionError.missingToolsDirective("Package.swift")) {
            _ = try ManifestExtractor.extract(from: archive, bytes: bytes)
        }
    }

    // MARK: - 체크섬

    @Test func checksumMatchesKnownAndRoundTrips() {
        let emptyHex = SourceArchiveChecksum.sha256Hex([])
        #expect(emptyHex == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(Checksum.isSHA256Hex(emptyHex))
        #expect(Checksum.sha256HexToBase64(emptyHex) != nil)

        let hex = SourceArchiveChecksum.sha256Hex(Array("hello".utf8))
        #expect(hex == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    }
}
