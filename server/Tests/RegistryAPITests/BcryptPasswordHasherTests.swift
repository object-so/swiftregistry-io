import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// ``BcryptPasswordHasher`` — 해시·검증 round-trip(CI에서 실행, 속도를 위해 낮은 cost).
final class BcryptPasswordHasherTests: XCTestCase {
    private let hasher = BcryptPasswordHasher(cost: 4)   // 테스트 전용 낮은 work factor.

    func testHashThenVerifyRoundTrip() throws {
        let hash = try hasher.hash("correct horse battery staple")
        XCTAssertNotEqual(hash, "correct horse battery staple")   // 평문이 아님
        XCTAssertTrue(try hasher.verify("correct horse battery staple", against: hash))
        XCTAssertFalse(try hasher.verify("wrong password", against: hash))
    }

    func testSaltMakesHashesDiffer() throws {
        // bcrypt는 무작위 salt를 포함하므로 같은 비밀번호도 매번 다른 해시를 낸다(둘 다 검증은 통과).
        let h1 = try hasher.hash("same-password")
        let h2 = try hasher.hash("same-password")
        XCTAssertNotEqual(h1, h2)
        XCTAssertTrue(try hasher.verify("same-password", against: h1))
        XCTAssertTrue(try hasher.verify("same-password", against: h2))
    }
}
