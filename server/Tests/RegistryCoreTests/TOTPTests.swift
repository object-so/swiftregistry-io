import Foundation
import Testing
@testable import RegistryCore

struct TOTPTests {
    @Test
    func rfc6238SHA1Vectors() {
        let secret = Data("12345678901234567890".utf8)
        let vectors: [(Int64, String)] = [(59, "94287082"), (1_111_111_109, "07081804"), (1_111_111_111, "14050471"), (1_234_567_890, "89005924"), (2_000_000_000, "69279037"), (20_000_000_000, "65353130")]
        for (time, expected) in vectors {
            #expect(TOTP.code(secret: secret, step: time / 30, digits: 8) == expected)
        }
    }
    @Test
    func windowBoundariesAndReplayFloor() {
        let secret = Data("12345678901234567890".utf8)
        let step: Int64 = 1000
        let now = Date(timeIntervalSince1970: Double(step * 30))
        for candidate in [step - 1, step, step + 1] {
            let code = TOTP.code(secret: secret, step: candidate)
            #expect(TOTP.matchingStep(code: code, secret: secret, now: now, lastUsedStep: nil) == candidate)
            #expect(TOTP.matchingStep(code: code, secret: secret, now: now, lastUsedStep: candidate) == nil)
        }
        for candidate in [step - 2, step + 2] {
            #expect(TOTP.matchingStep(code: TOTP.code(secret: secret, step: candidate), secret: secret, now: now, lastUsedStep: nil) == nil)
        }
        let previous = TOTP.code(secret: secret, step: step - 1)
        #expect(TOTP.matchingStep(code: previous, secret: secret, now: now.addingTimeInterval(29.999), lastUsedStep: nil) == step - 1)
        #expect(TOTP.matchingStep(code: previous, secret: secret, now: now.addingTimeInterval(30), lastUsedStep: nil) == nil)
        #expect(TOTP.matchingStep(code: "１２３４５６", secret: secret, now: now, lastUsedStep: nil) == nil)
    }
    @Test
    func secretEncryptionIsRandomizedAndBoundToUserAndPepper() throws {
        let hasher = try TokenHasher(pepper: "fixture-pepper")
        let secret = TOTP.newSecret(), userID = UUID()
        let first = try hasher.sealTOTP(secret, userID: userID)
        let second = try hasher.sealTOTP(secret, userID: userID)
        #expect(first != second)
        #expect(first != secret)
        #expect(try hasher.openTOTP(first, userID: userID) == secret)
        #expect(throws: (any Error).self) { try hasher.openTOTP(first, userID: UUID()) }
        #expect(throws: (any Error).self) { try TokenHasher(pepper: "other").openTOTP(first, userID: userID) }
        var corrupted = first; corrupted[corrupted.startIndex] ^= 1
        #expect(throws: (any Error).self) { try hasher.openTOTP(corrupted, userID: userID) }
        #expect(TOTP.base32(Data("foo".utf8)) == "MZXW6")
    }
}
