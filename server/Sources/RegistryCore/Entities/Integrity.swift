/// 엔티티 내부에서 공용으로 쓰는 무결성 값 검증 헬퍼.
enum Integrity {
    /// 소문자 SHA-256 hex 문자열(정확히 64자, `[0-9a-f]`)인가.
    static func isSHA256Hex(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { character in
            (character.isASCII && character.isNumber) || ("a"..."f").contains(character)
        }
    }

    /// DB CHECK용 SHA-256 hex 정규식(Postgres `~`).
    static let sha256HexPattern = "^[0-9a-f]{64}$"
}
