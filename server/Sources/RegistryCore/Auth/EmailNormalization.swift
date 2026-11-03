import Foundation

/// 이메일 정규화·검증(순수). DB의 `lower(email)` CHECK·UNIQUE와 일치하도록 트림+소문자화하고, 과도하게
/// 엄격하지 않은 형식 검증을 한다(공백 없는 `local@domain`, 점 포함 도메인).
public enum EmailNormalization {
    /// 앞뒤 공백 제거 + 소문자. 저장·조회·중복 검사 모두 이 정규형을 쓴다.
    public static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 최소 형식 검증: 정확히 하나의 `@`, 비어 있지 않은 local/domain, 점 포함 도메인, 공백 없음, 254자 이하.
    public static func isValid(_ email: String) -> Bool {
        guard email.count <= 254, !email.contains(where: { $0.isWhitespace }) else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0], domain = parts[1]
        guard !local.isEmpty, !domain.isEmpty, domain.contains(".") else { return false }
        guard !domain.hasPrefix("."), !domain.hasSuffix(".") else { return false }
        return true
    }
}
