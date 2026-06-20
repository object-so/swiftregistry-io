import Foundation

/// 압축 없는(stored) 최소 ZIP 아카이브를 **결정론적**으로 생성한다(고정 콘텐츠 → 동일 바이트·동일
/// 체크섬). 타임스탬프는 0으로 고정한다. 데모 소스 아카이브 시드 + publish 검증/추출 테스트 픽스처용
/// (외부 의존성 없음). ``ZipReader``가 같은 포맷을 역으로 읽어 round-trip 테스트가 가능하다.
public enum ZipArchive {
    /// `files`(경로, 내용)를 담은 zip 바이트를 만든다. 모두 store(method 0), 시간/날짜 0.
    public static func make(files: [(name: String, content: [UInt8])]) -> [UInt8] {
        var output: [UInt8] = []
        var central: [UInt8] = []

        func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xff), UInt8(value >> 8)] }
        func le32(_ value: UInt32) -> [UInt8] {
            [UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 24) & 0xff)]
        }

        for (name, content) in files {
            let nameBytes = Array(name.utf8)
            let crc = CRC32.checksum(content)
            let size = UInt32(content.count)
            let offset = UInt32(output.count)

            // Local file header.
            output += [0x50, 0x4b, 0x03, 0x04]
            output += le16(20) + le16(0) + le16(0)        // version needed / flags / method(store)
            output += le16(0) + le16(0)                   // mod time / date (0 — 결정론적)
            output += le32(crc) + le32(size) + le32(size) // crc / comp / uncomp
            output += le16(UInt16(nameBytes.count)) + le16(0)
            output += nameBytes + content

            // Central directory header.
            central += [0x50, 0x4b, 0x01, 0x02]
            central += le16(20) + le16(20) + le16(0) + le16(0)   // made by / needed / flags / method
            central += le16(0) + le16(0)                          // time / date
            central += le32(crc) + le32(size) + le32(size)
            central += le16(UInt16(nameBytes.count)) + le16(0) + le16(0)  // fname / extra / comment len
            central += le16(0) + le16(0) + le32(0)                // disk / internal / external attrs
            central += le32(offset)
            central += nameBytes
        }

        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(central.count)
        output += central

        // End of central directory.
        output += [0x50, 0x4b, 0x05, 0x06]
        output += le16(0) + le16(0)
        output += le16(UInt16(files.count)) + le16(UInt16(files.count))
        output += le32(cdSize) + le32(cdOffset)
        output += le16(0)
        return output
    }
}

/// CRC-32(IEEE, 다항식 0xEDB88320) — zip 엔트리 체크섬용. 검증기가 stored 엔트리 무결성을 확인한다.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var c = UInt32(index)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    /// 임의의 `UInt8` 시퀀스(배열/ArraySlice 등)의 CRC-32. 슬라이스 복사 없이 계산한다.
    static func checksum<S: Sequence>(_ bytes: S) -> UInt32 where S.Element == UInt8 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}
