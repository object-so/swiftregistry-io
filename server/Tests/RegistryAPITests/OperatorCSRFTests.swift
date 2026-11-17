@testable import RegistryAPI
import RegistryCore
import XCTest

final class OperatorCSRFTests: XCTestCase {
    func testOperatorTokenHashRequiresCanonicalSHA256Hex() {
        XCTAssertTrue(isOperatorTokenHash(String(repeating: "a", count: 64)))
        for value in ["", String(repeating: "a", count: 63), String(repeating: "A", count: 64),
                      String(repeating: "g", count: 64), String(repeating: "a", count: 64) + "\n"] {
            XCTAssertFalse(isOperatorTokenHash(value))
        }
    }

    func testCustomerAndOperatorCSRFAudiencesCannotBeExchanged() throws {
        let hasher = try TokenHasher(pepper: "operator-csrf-synthetic-fixture")
        for session in ["", "same-token-in-two-realms"] {
            let customer = DashboardCSRF.token(hasher: hasher, session: session)
            let admin = OperatorCSRF.token(hasher: hasher, session: session)
            XCTAssertFalse(OperatorCSRF.verifies(customer, hasher: hasher, session: session))
            XCTAssertFalse(hasher.verifiesCSRFToken(admin, sessionToken: session))
            XCTAssertTrue(OperatorCSRF.verifies(admin, hasher: hasher, session: session))
            XCTAssertFalse(OperatorCSRF.verifies(admin, hasher: hasher, session: session + "changed"))
        }
        for production in [false, true] {
            XCTAssertNotEqual(OperatorCookie.sessionName(production: production), SessionCookie.name)
            XCTAssertNotEqual(OperatorCookie.csrfName(production: production), DashboardCSRF.cookieName(production: production))
        }
    }
}
