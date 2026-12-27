import Crypto
import Vapor
import Foundation
@testable import RegistryAPI

struct EmptyPasskeyFixture: Content {
    var currentPassword = "current-password-fixture"
}

/// A dummy ES256 authenticator, deliberately able to sign either RP to test server-side provenance.
enum PasskeyRealmFixture {
    struct Payload: Content {
        struct Credential: Content {
            struct Response: Content {
                let clientDataJSON: String
                var attestationObject: String?
                var authenticatorData: String?
                var signature: String?
            }
            let id: String
            let rawId: String
            var type = "public-key"
            let response: Response
            var clientExtensionResults: [String: String] = [:]
        }
        var name = "Realm fixture"
        var currentPassword = "current-password-fixture"
        let credential: Credential
    }

    private static func text(_ value: String) -> Data {
        precondition(value.utf8.count < 24)
        return Data([0x60 + UInt8(value.utf8.count)]) + Data(value.utf8)
    }

    private static func bytes(_ value: Data) -> Data {
        precondition(value.count < 256)
        return Data([0x58, UInt8(value.count)]) + value
    }

    private static func clientData(type: String, challenge: String, origin: URL) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["type": type, "challenge": challenge,
            "origin": origin.absoluteString, "crossOrigin": false])
    }

    static func cosePublicKey(_ key: P256.Signing.PrivateKey) -> Data {
        let publicKey = key.publicKey.x963Representation
        precondition(publicKey.count == 65)
        return  Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
            + publicKey.subdata(in: 1..<33) + Data([0x22, 0x58, 0x20]) + publicKey.subdata(in: 33..<65)
    }

    static func registration(key: P256.Signing.PrivateKey, credentialID: Data, challenge: String, origin: URL) throws -> Payload {
        precondition(credentialID.count < 256)
        let cose = cosePublicKey(key)
        let authData = Data(SHA256.hash(data: Data(origin.host!.utf8))) + Data([0x45, 0, 0, 0, 0])
            + Data(repeating: 0, count: 16) + Data([0, UInt8(credentialID.count)]) + credentialID + cose
        let attestation = Data([0xa3]) + text("fmt") + text("none")
            + text("attStmt") + Data([0xa0]) + text("authData") + bytes(authData)
        let client = try clientData(type: "webauthn.create", challenge: challenge, origin: origin)
        let id = PasskeyController.base64(credentialID)
        return Payload(credential: .init(id: id, rawId: id, response: .init(clientDataJSON: PasskeyController.base64(client),
            attestationObject: PasskeyController.base64(attestation))))
    }

    static func assertion(key: P256.Signing.PrivateKey, credentialID: Data, challenge: String, origin: URL, counter: UInt32,
                          flags: UInt8 = 0x05, relyingPartyID: String? = nil) throws -> Payload {
        let client = try clientData(type: "webauthn.get", challenge: challenge, origin: origin)
        let count = withUnsafeBytes(of: counter.bigEndian) { Data($0) }
        let authData = Data(SHA256.hash(data: Data((relyingPartyID ?? origin.host!).utf8))) + Data([flags]) + count
        let signature = try key.signature(for: authData + Data(SHA256.hash(data: client))).derRepresentation
        let id = PasskeyController.base64(credentialID)
        return Payload(credential: .init(id: id, rawId: id, response: .init(clientDataJSON: PasskeyController.base64(client),
            authenticatorData: PasskeyController.base64(authData), signature: PasskeyController.base64(signature))))
    }
}
