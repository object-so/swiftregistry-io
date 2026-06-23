/// 비밀번호 해시·검증 추상화. 평문 비밀번호는 절대 저장/로그하지 않고, 단방향 해시(`User.passwordHash`)만
/// 저장한다. RegistryCore는 Vapor 비의존이므로 **프로토콜만** 두고, 구현(Argon2id/bcrypt)은 RegistryAPI가
/// 제공한다(예: Vapor `Bcrypt`). Argon2id로 교체하더라도 이 경계는 그대로다.
///
/// **계약**: `hash`는 salt를 포함한 자기서술적 해시 문자열을 반환하고, `verify`는 제시 평문이 그 해시를
/// 만들었는지 상수시간으로 판정한다. NULL/빈 저장 해시에 대한 검증은 호출부가 **fail-closed**(거부)한다.
public protocol PasswordHashing: Sendable {
    /// 평문 비밀번호를 단방향 해시한다(salt 포함, 자기서술적 문자열). **async** — bcrypt/Argon2 같은
    /// CPU 집약 KDF는 이벤트 루프를 막지 않도록 백그라운드 스레드풀에서 실행한다.
    func hash(_ plaintext: String) async throws -> String
    /// 제시 평문이 주어진 해시를 만들었는지 검증한다(상수시간). async — KDF는 스레드풀에서 실행.
    func verify(_ plaintext: String, against hash: String) async throws -> Bool
}
