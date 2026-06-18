/// scope·package name 식별자 구문 규칙(SwiftPM 레지스트리, SE-0292).
///
/// 공통 형태: **알파뉴메릭(ASCII)으로 시작**, 지정한 구분자만 허용하되 구분자는
/// 선두·말미·연속으로 올 수 없으며, 전체 길이는 `maxLength` 이하이다.
enum IdentifierRules {
    /// 식별자 구문 검증. 호출 전에 대소문자 정규화(소문자)를 끝냈다고 가정하지 않으며,
    /// 문자 분류는 ASCII 알파뉴메릭만 인정한다(유니코드 letter/number는 거부).
    static func isValid(_ value: String, separators: Set<Character>, maxLength: Int) -> Bool {
        guard (1...maxLength).contains(value.count) else { return false }
        let chars = Array(value)
        for (index, character) in chars.enumerated() {
            if separators.contains(character) {
                // 선두·말미 구분자 금지.
                if index == 0 || index == chars.count - 1 { return false }
                // 연속 구분자 금지.
                if separators.contains(chars[index - 1]) { return false }
            } else if !isASCIIAlphanumeric(character) {
                return false
            }
        }
        return true
    }

    private static func isASCIIAlphanumeric(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }
}
