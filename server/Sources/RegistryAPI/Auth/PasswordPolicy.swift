import Foundation

/// 약한 비밀번호 거부 정책(순수·결정적·사전 미사용). 길이 12~256자 + 소문자 기준 흔한 값 blocklist.
/// 무거운 사전 대신 길이 하한 + 소규모 blocklist를 테스트 가능한 최소 기준으로 둔다.
enum PasswordPolicy {
    static let minLength = 12
    static let maxLength = 256

    /// 흔한/추측 가능한 비밀번호(소문자 비교). 전부 12자 이상이라 길이만으로는 통과하는 값들을 막는다.
    static let blocklist: Set<String> = [
        "password1234", "passw0rd1234", "password123!", "123456789012", "1234567890ab",
        "qwertyuiop12", "qwerty123456", "letmein12345", "iloveyou1234", "admin1234567",
        "welcome12345", "monkey123456", "dragon123456", "baseball1234", "football1234",
        "abcdefghijkl", "111111111111", "000000000000", "changeme1234", "trustno12345",
        "swiftregistry", "registry1234", "p@ssw0rd1234", "qazwsxedc123", "secret123456",
    ]

    /// 정책 통과 여부. 길이 범위 + blocklist 미포함.
    static func isAcceptable(_ password: String) -> Bool {
        guard (minLength...maxLength).contains(password.count) else { return false }
        return !blocklist.contains(password.lowercased())
    }
}
