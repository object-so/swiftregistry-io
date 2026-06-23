import Vapor
import RegistryCore

/// ``PasswordHashing``의 bcrypt 구현(Vapor `Bcrypt` — 이미 의존 그래프에 있어 **새 의존성 없음**, 잘 검증된
/// 구현). bcrypt 해시는 salt와 cost를 자기서술적으로 포함한다. Argon2id가 더 바람직하나 swift-crypto가
/// Argon2를 제공하지 않고 시스템 libargon2는 CI 컨테이너에 없으므로(공급망 리스크), 에픽이 허용한 bcrypt를
/// 채택한다. 추후 검증된 순수-Swift Argon2id로 이 구현만 교체할 수 있다(프로토콜 경계 불변).
public struct BcryptPasswordHasher: PasswordHashing {
    /// bcrypt work factor(2^cost 라운드). 운영 기본 12. 테스트는 속도를 위해 낮춘다.
    public let cost: Int

    public init(cost: Int = 12) {
        self.cost = cost
    }

    public func hash(_ plaintext: String) throws -> String {
        try Bcrypt.hash(plaintext, cost: cost)
    }

    public func verify(_ plaintext: String, against hash: String) throws -> Bool {
        try Bcrypt.verify(plaintext, created: hash)
    }
}
