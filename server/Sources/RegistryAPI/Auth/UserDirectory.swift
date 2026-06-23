import Foundation

/// 사용자 조회/생성의 추상화(signup/login이 사용). 운영은 ``FluentUserDirectory``(요청 DB), 테스트는 스텁을
/// 주입한다 — **로그인 열거 방지 로직을 DB 없이 CI에서 검증**하기 위함. ``SessionManaging``과 동형 seam.
public protocol UserDirectory: Sendable {
    /// 정규화된 이메일로 사용자를 찾는다(없으면 nil). 평문 비밀번호는 다루지 않는다(해시만).
    func findByEmail(_ email: String) async throws -> StoredUser?
    /// 사용자를 만든다. 이메일 중복(UNIQUE 위반)이면 **false**(열거 방지 위해 호출부가 동일 응답), 생성되면 true.
    func create(email: String, name: String, passwordHash: String) async throws -> Bool
}

/// 비밀 제외 사용자 메타데이터 + 비밀번호 해시(검증용). 평문은 절대 담지 않는다.
public struct StoredUser: Sendable, Equatable {
    public let id: UUID
    public let email: String
    public let name: String
    public let passwordHash: String?

    public init(id: UUID, email: String, name: String, passwordHash: String?) {
        self.id = id
        self.email = email
        self.name = name
        self.passwordHash = passwordHash
    }
}
