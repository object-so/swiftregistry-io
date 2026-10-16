import XCTVapor
import RegistryCore
@testable import RegistryAPI

extension XCTHTTPRequest {
    mutating func addCSRF(hasher: TokenHasher, production: Bool = false) {
        var cookies = headers.cookie ?? HTTPCookies()
        let session = cookies[SessionCookie.name]?.string ?? ""
        let token = hasher.csrfToken(sessionToken: session, nonce: "fixture-nonce-012345678901234567890123456789")
        cookies[DashboardCSRF.cookieName(production: production)] = .init(string: token)
        headers.cookie = cookies
        headers.replaceOrAdd(name: DashboardCSRF.header, value: token)
    }
}
