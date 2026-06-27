/// 패키지 공개 범위. **public**은 익명(무인증) read 허용, **private**는 인증 + `package:read` + 소유 org 멤버십을
/// 요구한다(실제 강제는 #50 read 게이트). 원시 문자열로 저장하므로(``Package/visibilityRaw``) 마이그레이션이
/// `ALTER TABLE ADD COLUMN`만으로 끝난다(`@Enum` Postgres 타입 불필요 — `Token.scopesRaw`와 동형).
public enum PackageVisibility: String, Sendable, Codable, Equatable, CaseIterable {
    case `public`
    case `private`
}
