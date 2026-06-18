import Foundation

/// 체크섬 검증·변환 공개 헬퍼. 엔티티(내부 `Integrity`)와 RegistryAPI(예: `Digest` 헤더)가 공유한다.
public enum Checksum {
    /// 소문자 SHA-256 hex 문자열(정확히 64자, `[0-9a-f]`)인가.
    public static func isSHA256Hex(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { character in
            (character.isASCII && character.isNumber) || ("a"..."f").contains(character)
        }
    }

    /// 소문자 SHA-256 hex를 **원시 다이제스트의 base64**로 변환한다(RFC 3230/9530 `Digest: sha-256=<base64>`).
    /// 재해시하지 않고 저장된 hex를 그대로 디코드하므로, 메타데이터 checksum과 항상 일치한다.
    /// 유효한 SHA-256 hex가 아니면 `nil`.
    public static func sha256HexToBase64(_ hex: String) -> String? {
        guard isSHA256Hex(hex) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(32)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes).base64EncodedString()
    }
}
