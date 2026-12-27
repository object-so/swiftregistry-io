import Crypto
import Foundation
@testable import RegistryAPI
import WebAuthn
import XCTest

// The close-payment scenarios consume counters 21 and 22. Pin this boundary in
// the DB test too, so a later fixture change cannot mask an origin or UV failure.
enum OperatorLoginDenial: String, CaseIterable {
    case origin, uv, counter

    func assertion(key: P256.Signing.PrivateKey, credentialID: Data, challenge: String,
                   origin: OperatorOrigin) throws -> PasskeyRealmFixture.Payload {
        let clientOrigin = self == .origin ? "https://console.example.com" : origin.origin
        return try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: challenge,
            origin: XCTUnwrap(URL(string: clientOrigin)), counter: self == .counter ? 22 : 23,
            flags: self == .uv ? 0x01 : 0x05, relyingPartyID: origin.relyingPartyID)
    }
}

final class OperatorLoginAssertionTests: XCTestCase {
    func testEachLoginDenialIsIndependentOfOtherChecks() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: false)
        let challenge = Data(UUID().uuidString.utf8)
        let key = P256.Signing.PrivateKey()
        let id = Data(UUID().uuidString.utf8)
        for denial in OperatorLoginDenial.allCases {
            let assertion = try denial.assertion(key: key, credentialID: id,
                challenge: PasskeyController.base64(challenge), origin: origin)
            let payload = try JSONDecoder().decode(PasskeyController.Assertion.self, from: JSONEncoder().encode(assertion))
            func verify(expectedOrigin: String, requireUV: Bool, stored: UInt32) throws -> UInt32 {
                let manager = WebAuthnManager(configuration: .init(relyingPartyID: origin.relyingPartyID,
                    relyingPartyName: "Swift Registry Operators", relyingPartyOrigin: expectedOrigin))
                return try manager.finishAuthentication(credential: payload.credential, expectedChallenge: Array(challenge),
                    credentialPublicKey: Array(PasskeyRealmFixture.cosePublicKey(key)), credentialCurrentSignCount: stored,
                    requireUserVerification: requireUV).newSignCount
            }
            XCTAssertThrowsError(try verify(expectedOrigin: origin.origin, requireUV: true, stored: 22), denial.rawValue)
            // A matching verifier must accept the *same* signature and challenge
            // when only the single intentionally mismatched input changes.
            switch denial {
            case .origin:
                XCTAssertEqual(try verify(expectedOrigin: "https://console.example.com", requireUV: true, stored: 22), 23)
            case .uv:
                XCTAssertEqual(try verify(expectedOrigin: origin.origin, requireUV: false, stored: 22), 23)
            case .counter:
                XCTAssertEqual(try verify(expectedOrigin: origin.origin, requireUV: true, stored: 21), 22)
            }
        }
    }
}
