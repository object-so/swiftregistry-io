import Foundation

struct OperatorLoginContext: Codable, Sendable {
    let version: Int
    let origin: String
    let relyingPartyID: String
    let issuedAt: Date
    let expiresAt: Date

    init(origin: OperatorOrigin, now: Date = Date()) {
        version = 1
        self.origin = origin.origin
        relyingPartyID = origin.relyingPartyID
        issuedAt = now
        expiresAt = now.addingTimeInterval(300)
    }

    func matches(_ expected: OperatorOrigin, now: Date = Date()) -> Bool {
        version == 1 && origin == expected.origin && relyingPartyID == expected.relyingPartyID &&
            issuedAt <= now && expiresAt > now && expiresAt <= issuedAt.addingTimeInterval(300)
    }
}
