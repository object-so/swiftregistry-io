import XCTest
import Foundation
@testable import RegistryAPI
import RegistryCore

/// ``ZlibInflate``(raw-deflate inflate + streaming cap)와, 검증기·추출기 시임 통합을 실제 deflate 바이트로
/// 검증한다. 픽스처는 Python `zlib`/`zipfile`로 생성한 raw-deflate / DEFLATED ZIP이다(base64 인라인).
final class ZlibInflateTests: XCTestCase {
    private func bytes(_ base64: String) -> [UInt8] {
        guard let data = Data(base64Encoded: base64) else {
            XCTFail("invalid base64 fixture"); return []
        }
        return Array(data)
    }

    // raw deflate of "// swift-tools-version:5.9\nimport PackageDescription\n" (len 53, CRC 0x29f50d9c)
    private let fix1Deflate = "09dXKC7PTCvRLcnPzynWLUstKs7Mz7My1bPkyswtyC8qUQhITM5OTE91SS1OLsosKAHKcgEA"
    private let fix1Plain = "// swift-tools-version:5.9\nimport PackageDescription\n"
    // raw deflate of 1,000,000 zero bytes (highly compressible — zip-bomb cap 검증용)
    private let fix2ZerosDeflate = "7cEBAQAAAIIg/69uSEABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACvBg=="

    func testInflatesRawDeflateRoundTrip() throws {
        let input = bytes(fix1Deflate)
        let output = try ZlibInflate.inflateRaw(input[...], maxOutputBytes: 4096)
        XCTAssertEqual(String(bytes: output, encoding: .utf8), fix1Plain)
        XCTAssertEqual(output.count, 53)
    }

    func testInflatesHighlyCompressibleUpToCap() throws {
        let output = try ZlibInflate.inflateRaw(bytes(fix2ZerosDeflate)[...], maxOutputBytes: 1_000_000)
        XCTAssertEqual(output.count, 1_000_000)
        XCTAssertTrue(output.allSatisfy { $0 == 0 })
    }

    func testOutputCapExceededThrows() {
        // 1,000,000 zero로 펴지는 스트림을 cap 1000으로 풀면 즉시 중단·throw(전부 풀지 않음).
        XCTAssertThrowsError(try ZlibInflate.inflateRaw(bytes(fix2ZerosDeflate)[...], maxOutputBytes: 1000)) { error in
            XCTAssertEqual(error as? ZlibInflate.InflateError, .outputCapExceeded)
        }
    }

    func testOutputCapExceededAcrossChunks() {
        // 첫 64KB 청크는 cap(100KB) 이하지만 둘째 청크에서 누적이 초과 → 다중 청크 경계에서 중단·throw
        // (전부 풀고 비교하지 않음을 보장: 1,000,000 zero를 100KB cap으로).
        XCTAssertThrowsError(try ZlibInflate.inflateRaw(bytes(fix2ZerosDeflate)[...], maxOutputBytes: 100_000)) { error in
            XCTAssertEqual(error as? ZlibInflate.InflateError, .outputCapExceeded)
        }
    }

    func testNegativeCapThrows() {
        XCTAssertThrowsError(try ZlibInflate.inflateRaw(bytes(fix1Deflate)[...], maxOutputBytes: -1)) { error in
            XCTAssertEqual(error as? ZlibInflate.InflateError, .outputCapExceeded)
        }
    }

    func testCorruptInputThrows() {
        // 0xFF 첫 바이트 → BTYPE=11(예약/무효) → Z_DATA_ERROR.
        XCTAssertThrowsError(try ZlibInflate.inflateRaw([0xFF, 0xFF, 0xFF, 0xFF, 0xFF][...], maxOutputBytes: 4096))
    }

    func testTruncatedStreamThrows() {
        // 완전한 스트림에서 끝부분을 자르면 Z_STREAM_END에 도달하지 못함 → throw.
        let full = bytes(fix1Deflate)
        let truncated = Array(full.dropLast(4))
        XCTAssertThrowsError(try ZlibInflate.inflateRaw(truncated[...], maxOutputBytes: 4096))
    }

    func testEmptyDeflatePayloadRejected() {
        // 빈 raw-deflate 페이로드는 종료 블록 마커가 없어 유효하지 않다 → 거부(빈 파일은 stored로 저장되며
        // 이 경로로 오지 않는다). 일부 ZIP 추출기가 거부하는 아카이브를 저장·서빙하지 않도록.
        XCTAssertThrowsError(try ZlibInflate.inflateRaw([][...], maxOutputBytes: 100)) { error in
            XCTAssertEqual(error as? ZlibInflate.InflateError, .truncated)
        }
    }

    func testTrailingBytesAfterStreamRejected() {
        // 유효한 raw-deflate 뒤에 잉여 바이트가 붙으면(선언 compressedSize 안에 숨김) 거부해야 한다
        // (Z_STREAM_END인데 avail_in>0 — 위변조/모호 아카이브 차단).
        let withTrailer = bytes(fix1Deflate) + [0x00, 0x42, 0xFF]
        XCTAssertThrowsError(try ZlibInflate.inflateRaw(withTrailer[...], maxOutputBytes: 4096)) { error in
            XCTAssertEqual(error as? ZlibInflate.InflateError, .trailingBytes)
        }
    }

    // 통합: 실제 DEFLATED ZIP을 검증기 + 추출기에 ZlibInflate를 주입해 매니페스트를 복원한다(end-to-end 시임).
    private let fix3Zip = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="

    func testValidatesAndExtractsRealDeflatedArchive() throws {
        let zip = bytes(fix3Zip)
        let validated = try ArchiveValidator.validate(zip, inflate: ZlibInflate.zipInflate)
        XCTAssertEqual(validated.entries.count, 3)

        let pkg = try ManifestExtractor.extract(from: validated, bytes: zip, inflate: ZlibInflate.zipInflate)
        XCTAssertEqual(pkg.defaultManifest.filename, "Package.swift")
        XCTAssertTrue(pkg.defaultManifest.content.hasPrefix("// swift-tools-version:5.9"))
        XCTAssertEqual(pkg.versionedManifests.count, 1)
        XCTAssertEqual(pkg.versionedManifests.first?.filename, "Package@swift-5.10.swift")
        XCTAssertTrue(pkg.versionedManifests.first?.content.hasPrefix("// swift-tools-version:5.10") ?? false)
    }

    // fix3와 동일하되 첫 엔트리(Package.swift)의 CRC를 LFH/CD에 **일관되게** 오염시킨 ZIP. LFH↔CD 조정은
    // 통과하지만(둘 다 같은 잘못된 값) 실제 inflate 출력의 CRC와 불일치 → 검증기가 거부해야 한다(위변조 차단).
    private let fix4CrcBadZip = "UEsDBBQAAAAIAAAAIQD5aI+AUAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEA+WiPgFAAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="

    func testValidateRejectsDeflatedZipWithCrcMismatch() {
        // 실 ZlibInflate를 주입한 채로 검증기를 통과시키면, inflate는 성공하나 CRC가 메타데이터와 달라 거부.
        XCTAssertThrowsError(try ArchiveValidator.validate(bytes(fix4CrcBadZip), inflate: ZlibInflate.zipInflate)) { error in
            XCTAssertEqual(error as? ArchiveValidationError, .deflateVerificationFailed("MyPkg/Package.swift"))
        }
    }
}
