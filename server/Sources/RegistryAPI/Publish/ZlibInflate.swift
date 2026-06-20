import CZlib
import RegistryCore

/// ZIP의 deflate(method 8) 엔트리를 푸는 **raw-inflate**. ZIP은 zlib/gzip 래퍼 없이 raw deflate 스트림을
/// 저장하므로 음수 windowBits로 초기화한다. RegistryCore의 ``ZipInflate`` 계약을 구현한다: 누적 출력이
/// `maxOutputBytes`를 넘는 **순간 즉시 중단·throw** 하여(streaming hard cap) 신뢰할 수 없는 입력의
/// zip-bomb 메모리 폭증을 막는다. 산출물의 크기/CRC 검증은 호출자(``ArchiveValidator``/
/// ``ManifestExtractor``)가 수행한다 — 여기서는 압축 해제와 상한만 책임진다.
enum ZlibInflate {
    enum InflateError: Swift.Error, Equatable {
        case initFailed(Int32)
        case corrupt(Int32)      // Z_DATA_ERROR/Z_NEED_DICT/Z_MEM_ERROR/Z_STREAM_ERROR
        case truncated           // 입력이 소진됐는데 스트림 끝(Z_STREAM_END)에 도달하지 못함
        case trailingBytes       // 스트림 끝 이후에도 입력이 남음(선언 compressedSize 안의 잉여/위변조 바이트)
        case outputCapExceeded   // 누적 출력이 maxOutputBytes 초과(zip-bomb 차단)
    }

    /// 검증기·추출기에 주입할 ``ZipInflate`` 클로저.
    static let zipInflate: ZipInflate = { deflated, maxOutputBytes in
        try inflateRaw(deflated, maxOutputBytes: maxOutputBytes)
    }

    /// `deflated`(raw deflate)를 풀어 바이트 배열로 반환한다. 누적 출력이 `maxOutputBytes`를 초과하는 즉시
    /// ``InflateError/outputCapExceeded``를 던진다(전부 푼 뒤 비교하지 않는다 — OOM 방지).
    static func inflateRaw(_ deflated: ArraySlice<UInt8>, maxOutputBytes: Int) throws -> [UInt8] {
        guard maxOutputBytes >= 0 else { throw InflateError.outputCapExceeded }
        // 빈 입력 = deflate 엔트리에 압축 페이로드가 없음. 유효한 raw-deflate는 최소한 종료 블록 마커를
        // 가지므로(빈 콘텐츠도 비-0 스트림) 빈 페이로드는 잘린/손상으로 거부한다 — 빈 파일은 stored(method 0)
        // 로 저장되며 이 inflate 경로로 오지 않는다(일부 ZIP 추출기가 거부하는 아카이브의 저장·서빙 방지).
        guard !deflated.isEmpty else { throw InflateError.truncated }

        var stream = z_stream()
        let initStatus = czlib_inflateInit_raw(&stream)
        guard initStatus == Z_OK else { throw InflateError.initFailed(initStatus) }
        defer { inflateEnd(&stream) }

        // next_in은 가변 포인터(비-const zlib)를 요구하므로 슬라이스를 연속 배열로 복사한다.
        var input = Array(deflated)
        var output: [UInt8] = []
        output.reserveCapacity(Swift.min(maxOutputBytes, Swift.max(input.count * 4, 64)))
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)

        return try input.withUnsafeMutableBufferPointer { inPtr -> [UInt8] in
            stream.next_in = inPtr.baseAddress
            stream.avail_in = uInt(inPtr.count)
            while true {
                let (status, produced): (Int32, Int) = chunk.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(outPtr.count)
                    let result = inflate(&stream, Z_NO_FLUSH)
                    return (result, outPtr.count - Int(stream.avail_out))
                }
                switch status {
                case Z_OK, Z_STREAM_END, Z_BUF_ERROR:
                    break
                default:
                    throw InflateError.corrupt(status)
                }
                if produced > 0 {
                    guard output.count + produced <= maxOutputBytes else {
                        throw InflateError.outputCapExceeded
                    }
                    output.append(contentsOf: chunk[0..<produced])
                }
                if status == Z_STREAM_END {
                    // 선언된 compressedSize 전체가 소비돼야 한다. 스트림 종료 후 입력이 남았다면 — 선언 길이
                    // 안에 숨겨진 trailing 바이트 — 모호·위변조로 간주해 거부한다(엄격 파싱; 호출자는 size/CRC만
                    // 검증하므로 이 잉여 바이트가 그냥 저장·서빙되는 것을 막는다).
                    guard stream.avail_in == 0 else { throw InflateError.trailingBytes }
                    return output
                }
                // 산출이 없고(진전 없음) 입력이 소진됐거나 버퍼 한계에 막힘 → 잘린 스트림.
                if produced == 0 && (stream.avail_in == 0 || status == Z_BUF_ERROR) {
                    throw InflateError.truncated
                }
            }
        }
    }
}
