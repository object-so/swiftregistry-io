import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import XCTVapor

final class OperatorRoleDenialDBTests: OperatorDBTestCase {
    func testOperatorAuditDeniesSecurityOperatorAndBillingRoles() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let scenarios: [[OperatorRole]] = [[.security], [.operator], [.billing], [.security, .operator, .billing, .support]]
            for roles in scenarios {
                let login = try await self.login(app, tokens: tokens, origin: origin, role: roles[0], additional: Array(roles.dropFirst()))
                try await app.test(.GET, "api/operator/auth/audit", headers: login.headers, afterResponse: { res async in
                    XCTAssertEqual(res.status, .forbidden, "\(roles)")
                })
            }
            let reads = try await self.events(app, "operator.audit.read")
            XCTAssertTrue(reads.isEmpty)
        }
    }

    func testTargetLookupsRequireTheActionRole() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            for role: OperatorRole in [.auditor, .operator, .billing, .support, .security, .superadmin] {
                let login = try await self.login(app, tokens: tokens, origin: origin, role: role)
                let before = try await OperatorAuditEvent.query(on: app.db).filter(\.$actorID == login.id).count()
                if role != .support {
                    try await app.test(.POST, "api/operator/auth/release", headers: login.headers,
                        beforeRequest: { try $0.content.encode(["scope": "fixture", "name": "quarantine", "version": "1.0.0"]) },
                        afterResponse: { res async in
                            XCTAssertEqual(res.status, role == .security || role == .superadmin ? .notFound : .forbidden, role.rawValue)
                        })
                }
                let expected: HTTPStatus = role == .superadmin ? .notFound : .forbidden
                for enabled in [false, true] {
                    app.trustedPublishingKeys = nil
                    configureTrustedPublishing(app, enabled: enabled, noOutbound: false)
                    try await app.test(.GET, "api/operator/auth/trusted-publishers/\(UUID())", headers: login.headers,
                        afterResponse: { res async in XCTAssertEqual(res.status, expected, role.rawValue) })
                }
                try await app.test(.GET, "api/operator/auth/supply-chain/candidates/\(UUID())", headers: login.headers,
                    afterResponse: { res async in XCTAssertEqual(res.status, expected, role.rawValue) })
                let after = try await OperatorAuditEvent.query(on: app.db).filter(\.$actorID == login.id).count()
                XCTAssertEqual(after, before)
            }
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(challenges, 0)
        }
    }

    func testActionCompletionRejectsRolesThatLackTheAction() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            configureTrustedPublishing(app, enabled: true, noOutbound: false)
            let assertion = try PasskeyRealmFixture.assertion(key: P256.Signing.PrivateKey(), credentialID: Data("boundary".utf8),
                challenge: PasskeyController.base64(Data(repeating: 1, count: 32)), origin: XCTUnwrap(URL(string: origin.origin)), counter: 1)
            let actions = OperatorActionContextTests.actions
            XCTAssertEqual(Set(actions.map(\.key)), Set(OperatorActionKey.allCases))
            let releaseActions: Set<OperatorActionKey> = [.quarantineRelease, .restoreRelease]
            let scenarios: [([OperatorRole], Set<OperatorActionKey>)] = [
                ([.security], releaseActions), ([.auditor], []), ([.support], []), ([.billing], []), ([.operator], []),
                ([.operator, .auditor, .support, .billing], []), ([.security, .auditor, .billing], releaseActions),
                ([.superadmin], Set(actions.map(\.key))),
            ]
            for (roles, allowed) in scenarios {
                let login = try await self.login(app, tokens: tokens, origin: origin, role: roles[0],
                    additional: Array(roles.dropFirst()), binding: tokens.generate().plaintext)
                let control = roles == [.superadmin]
                for action in actions where control ? action.key == .exportAudit : !allowed.contains(action.key) {
                    let body = ActionBody(action: action, locale: "ko", credential: assertion.credential)
                    try await app.test(.POST, "api/operator/auth/action", headers: login.headers,
                        beforeRequest: { try $0.content.encode(body) }, afterResponse: { res async in
                            XCTAssertEqual(res.status, control ? .unauthorized : .forbidden, "\(roles) \(action.key)")
                        })
                }
                let denied = try await self.events(app, "operator.action.denied")
                XCTAssertEqual(denied.filter { $0.actorID == login.id }.count, control ? 1 : 0)
            }
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            let invitations = try await OperatorInvitation.query(on: app.db).count()
            let quarantines = try await ReleaseQuarantine.query(on: app.db).count()
            XCTAssertEqual(challenges, 0)
            XCTAssertEqual(invitations, 0)
            XCTAssertEqual(quarantines, 0)
        }
    }
}
