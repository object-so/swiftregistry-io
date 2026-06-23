import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// ``BcryptPasswordHasher`` — 해시·검증 round-trip + bcrypt 함정(72바이트 truncation) 처리(CI에서 실행, 낮은 cost).
final class BcryptPasswordHasherTests: XCTestCase {
    private let hasher = BcryptPasswordHasher(cost: 4)   // 테스트 전용 낮은 work factor.

    func testHashThenVerifyRoundTrip() async throws {
        let hash = try await hasher.hash("correct horse battery staple")
        XCTAssertNotEqual(hash, "correct horse battery staple")   // 평문이 아님
        let ok = try await hasher.verify("correct horse battery staple", against: hash)
        XCTAssertTrue(ok)
        let bad = try await hasher.verify("wrong password", against: hash)
        XCTAssertFalse(bad)
    }

    func testSaltMakesHashesDiffer() async throws {
        // bcrypt는 무작위 salt를 포함하므로 같은 비밀번호도 매번 다른 해시를 낸다(둘 다 검증은 통과).
        let h1 = try await hasher.hash("same-password")
        let h2 = try await hasher.hash("same-password")
        XCTAssertNotEqual(h1, h2)
        let v1 = try await hasher.verify("same-password", against: h1)
        let v2 = try await hasher.verify("same-password", against: h2)
        XCTAssertTrue(v1)
        XCTAssertTrue(v2)
    }

    func testLongPasswordsBeyond72BytesDoNotCrossVerify() async throws {
        // 앞 72바이트가 동일하지만 그 뒤가 다른 두 긴 비밀번호. base64(sha256) 프리해시가 없으면 bcrypt가
        // 72바이트에서 잘라 같은 해시를 내(다른 비밀번호가 cross-verify) — 프리해시로 전체가 반영돼야 한다.
        let prefix = String(repeating: "a", count: 100)
        let password1 = prefix + "-ALPHA"
        let password2 = prefix + "-OMEGA"
        let hash1 = try await hasher.hash(password1)
        let sameVerifies = try await hasher.verify(password1, against: hash1)
        let otherVerifies = try await hasher.verify(password2, against: hash1)
        XCTAssertTrue(sameVerifies)
        XCTAssertFalse(otherVerifies,
                       "different >72-byte password sharing the first 72 bytes must NOT verify")
    }
}
