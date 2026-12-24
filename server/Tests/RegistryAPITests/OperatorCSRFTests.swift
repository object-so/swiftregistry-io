@testable import RegistryAPI
import RegistryCore
import Testing

struct OperatorCSRFTests {
    @Test
    func operatorTokenHashRequiresCanonicalSHA256Hex() {
        #expect(isOperatorTokenHash(String(repeating: "a", count: 64)))
        for value in ["", String(repeating: "a", count: 63), String(repeating: "A", count: 64),
                      String(repeating: "g", count: 64), String(repeating: "a", count: 64) + "\n"] {
            #expect(!isOperatorTokenHash(value))
        }
    }

    @Test
    func customerAndOperatorCSRFAudiencesCannotBeExchanged() throws {
        let hasher = try TokenHasher(pepper: "operator-csrf-synthetic-fixture")
        for session in ["", "same-token-in-two-realms"] {
            let customer = DashboardCSRF.token(hasher: hasher, session: session)
            let admin = OperatorCSRF.token(hasher: hasher, session: session)
            #expect(!OperatorCSRF.verifies(customer, hasher: hasher, session: session))
            #expect(!hasher.verifiesCSRFToken(admin, sessionToken: session))
            #expect(OperatorCSRF.verifies(admin, hasher: hasher, session: session))
            #expect(!OperatorCSRF.verifies(admin, hasher: hasher, session: session + "changed"))
        }
        for production in [false, true] {
            #expect(OperatorCookie.sessionName(production: production) != SessionCookie.name)
            #expect(OperatorCookie.csrfName(production: production) != DashboardCSRF.cookieName(production: production))
        }
    }
}
