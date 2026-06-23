import Crypto
import Foundation
import NIOCore
import NIOPosix
import Vapor
import RegistryCore

/// ``PasswordHashing``의 bcrypt 구현(Vapor `Bcrypt` — 이미 의존 그래프에 있어 **새 의존성 없음**, 검증된 구현).
///
/// 두 가지 bcrypt 함정을 처리한다:
/// 1. **72바이트 입력 한계**: bcrypt는 입력을 72바이트에서 자르므로 긴 비밀번호의 서로 다른 두 값이 같은 해시를
///    낼 수 있다. 비밀번호를 먼저 `base64(SHA-256(password))`(항상 44 ASCII, NUL 없음)로 줄여 **전체 비밀번호**가
///    반영되게 한다 — 길이 무제한 + truncation/NUL-truncation 회피.
/// 2. **이벤트 루프 블로킹**: cost-기반 bcrypt는 CPU 집약이라 요청 스레드에서 동기 실행하면 이벤트 루프를
///    막는다. `NIOThreadPool.singleton`에서 실행한다.
///
/// bcrypt 해시는 salt와 cost를 자기서술적으로 포함한다. Argon2id가 더 바람직하나 swift-crypto가 Argon2를
/// 제공하지 않고 시스템 libargon2는 CI 컨테이너에 없으므로(공급망 리스크), 에픽이 허용한 bcrypt를 채택한다.
/// 추후 검증된 순수-Swift Argon2id로 이 구현만 교체할 수 있다(프로토콜 경계 불변).
public struct BcryptPasswordHasher: PasswordHashing {
    /// bcrypt work factor(2^cost 라운드). 운영 기본 12. 테스트는 속도를 위해 낮춘다.
    public let cost: Int

    public init(cost: Int = 12) {
        self.cost = cost
    }

    public func hash(_ plaintext: String) async throws -> String {
        let prepared = Self.prepare(plaintext)
        let cost = self.cost
        return try await NIOThreadPool.singleton.runIfActive { try Bcrypt.hash(prepared, cost: cost) }
    }

    public func verify(_ plaintext: String, against hash: String) async throws -> Bool {
        let prepared = Self.prepare(plaintext)
        return try await NIOThreadPool.singleton.runIfActive { try Bcrypt.verify(prepared, created: hash) }
    }

    /// bcrypt 입력 전처리: `base64(SHA-256(password))`. 72바이트 truncation과 NUL-truncation을 동시에 피하고
    /// 임의 길이 비밀번호의 전체 바이트가 해시에 기여하게 한다(해시·검증 모두 동일 적용).
    static func prepare(_ plaintext: String) -> String {
        Data(SHA256.hash(data: Data(plaintext.utf8))).base64EncodedString()
    }
}
