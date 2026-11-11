import Foundation
import Testing
@testable import RegistryCore

@Suite("Checksum")
struct ChecksumTests {
    @Test("소문자 SHA-256 hex(64자)만 유효하다")
    func validatesSHA256Hex() {
        #expect(Checksum.isSHA256Hex(String(repeating: "a", count: 64)))
        #expect(Checksum.isSHA256Hex("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"))
        #expect(!Checksum.isSHA256Hex("ABCDEF"))                              // 대문자·짧음
        #expect(!Checksum.isSHA256Hex(String(repeating: "a", count: 63)))    // 63자
        #expect(!Checksum.isSHA256Hex(String(repeating: "A", count: 64)))    // 대문자
        #expect(!Checksum.isSHA256Hex(String(repeating: "g", count: 64)))    // 비-hex
    }

    @Test("Unicode grapheme clusters are not ASCII hexadecimal bytes")
    func rejectsUnicodeGraphemeClusters() {
        for suffix in ["a\u{FE0F}", "a\u{0301}", "b\u{FE0E}"] {
            let value = String(repeating: "a", count: 63) + suffix
            #expect(value.count == 64)
            #expect(value.utf8.count > 64)
            #expect(!Checksum.isSHA256Hex(value))
            #expect(Checksum.sha256HexToBase64(value) == nil)
        }
    }

    @Test("hex SHA-256를 원시 다이제스트의 base64로 변환한다(재해시 없음)")
    func convertsHexToBase64() {
        // 빈 문자열의 SHA-256 → 잘 알려진 base64.
        let emptyHex = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        #expect(Checksum.sha256HexToBase64(emptyHex) == "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=")
        // 잘못된 입력은 nil.
        #expect(Checksum.sha256HexToBase64("not-hex") == nil)
        #expect(Checksum.sha256HexToBase64(String(repeating: "a", count: 63)) == nil)
    }
}
