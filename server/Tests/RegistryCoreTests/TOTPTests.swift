import Foundation
import XCTest
@testable import RegistryCore

final class TOTPTests: XCTestCase {
    func testRFC6238SHA1Vectors() {
        let secret = Data("12345678901234567890".utf8)
        let vectors: [(Int64, String)] = [(59, "94287082"), (1_111_111_109, "07081804"), (1_111_111_111, "14050471"), (1_234_567_890, "89005924"), (2_000_000_000, "69279037"), (20_000_000_000, "65353130")]
        for (time, expected) in vectors {
            XCTAssertEqual(TOTP.code(secret: secret, step: time / 30, digits: 8), expected)
        }
    }
    func testWindowBoundariesAndReplayFloor() {
        let secret = Data("12345678901234567890".utf8)
        let step: Int64 = 1000
        let now = Date(timeIntervalSince1970: Double(step * 30))
        for candidate in [step - 1, step, step + 1] {
            let code = TOTP.code(secret: secret, step: candidate)
            XCTAssertEqual(TOTP.matchingStep(code: code, secret: secret, now: now, lastUsedStep: nil), candidate)
            XCTAssertNil(TOTP.matchingStep(code: code, secret: secret, now: now, lastUsedStep: candidate))
        }
        for candidate in [step - 2, step + 2] {
            XCTAssertNil(TOTP.matchingStep(code: TOTP.code(secret: secret, step: candidate), secret: secret, now: now, lastUsedStep: nil))
        }
        let previous = TOTP.code(secret: secret, step: step - 1)
        XCTAssertEqual(TOTP.matchingStep(code: previous, secret: secret, now: now.addingTimeInterval(29.999), lastUsedStep: nil), step - 1)
        XCTAssertNil(TOTP.matchingStep(code: previous, secret: secret, now: now.addingTimeInterval(30), lastUsedStep: nil))
        XCTAssertNil(TOTP.matchingStep(code: "１２３４５６", secret: secret, now: now, lastUsedStep: nil))
    }
    func testSecretEncryptionIsRandomizedAndBoundToUserAndPepper() throws {
        let hasher = try TokenHasher(pepper: "fixture-pepper")
        let secret = TOTP.newSecret(), userID = UUID()
        let first = try hasher.sealTOTP(secret, userID: userID)
        let second = try hasher.sealTOTP(secret, userID: userID)
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first, secret)
        XCTAssertEqual(try hasher.openTOTP(first, userID: userID), secret)
        XCTAssertThrowsError(try hasher.openTOTP(first, userID: UUID()))
        XCTAssertThrowsError(try TokenHasher(pepper: "other").openTOTP(first, userID: userID))
        var corrupted = first; corrupted[corrupted.startIndex] ^= 1
        XCTAssertThrowsError(try hasher.openTOTP(corrupted, userID: userID))
        XCTAssertEqual(TOTP.base32(Data("foo".utf8)), "MZXW6")
    }
}
