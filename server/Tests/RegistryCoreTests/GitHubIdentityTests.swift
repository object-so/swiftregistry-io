import Foundation
import Testing
@testable import RegistryCore

struct GitHubIdentityTests {
    let emails = Data(#"[{"email":"Member@Example.COM","primary":true,"verified":true}]"#.utf8)

    @Test func usesNumericSubjectAndPrivateVerifiedEmail() throws {
        for login in ["original", "renamed"] {
            let profile = Data("{\"id\":123456789,\"login\":\"\(login)\",\"email\":null}".utf8)
            let identity = try GitHubIdentity.profile(profile, emails: emails)
            #expect(identity.sub == "123456789")
            #expect(identity.email == "member@example.com")
        }
    }

    @Test func rejectsMissingUnverifiedOrAmbiguousEmail() {
        let profile = Data(#"{"id":123,"email":"public@example.com"}"#.utf8)
        for response in [
            "[]",
            #"[{"email":"member@example.com","primary":true,"verified":false}]"#,
            #"[{"email":"member@example.com","primary":false,"verified":true}]"#,
            #"[{"email":"member@example.com","primary":true,"verified":"true"}]"#,
            #"[{"email":"bad","primary":true,"verified":true}]"#,
            #"[{"email":"member@example.com","primary":true,"verified":true},{"email":"other@example.com","primary":true,"verified":true}]"#,
        ] {
            #expect(throws: (any Error).self) { try GitHubIdentity.profile(profile, emails: Data(response.utf8)) }
        }
    }

    @Test func rejectsInvalidSubjectsAndOversizedResponses() {
        for profile in [#"{"id":0}"#, #"{"id":-1}"#, #"{"id":"123"}"#, #"{"id":1.5}"#, #"{"login":"username-is-not-subject"}"#] {
            #expect(throws: (any Error).self) { try GitHubIdentity.profile(Data(profile.utf8), emails: emails) }
        }
        #expect(throws: (any Error).self) { try GitHubIdentity.profile(Data(repeating: 32, count: 131_073), emails: emails) }
        #expect(throws: (any Error).self) { try GitHubIdentity.profile(Data(#"{"id":123}"#.utf8), emails: Data(repeating: 32, count: 131_073)) }
    }

    @Test func rejectsExcessiveEmailListsAndControlCharacters() throws {
        let profile = Data(#"{"id":123}"#.utf8)
        var addresses: [[String: Any]] = [["email": "member@example.com", "primary": true, "verified": true]]
        addresses += Array(repeating: ["email": "other@example.com", "primary": false, "verified": true], count: 100)
        #expect(throws: (any Error).self) { try GitHubIdentity.profile(profile, emails: JSONSerialization.data(withJSONObject: addresses)) }
        let control = Data(#"[{"email":"member\u0000@example.com","primary":true,"verified":true}]"#.utf8)
        #expect(throws: (any Error).self) { try GitHubIdentity.profile(profile, emails: control) }
        #expect(try GitHubIdentity.profile(Data(#"{"id":9007199254740993}"#.utf8), emails: emails).sub == "9007199254740993")
    }
}
