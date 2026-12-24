import Crypto
import Fluent
import FluentPostgresDriver
import Foundation
@testable import RegistryAPI
@testable import RegistryCore
import Vapor
import XCTVapor

final class AuthFollowupDBTests: OperatorDBTestCase {
    func testTokenListAndRevokeRequireCurrentOwnerOnlyForLinkedUsers() async throws {
        try await withDB(includeReleases: true) { app in
            let org = try Organization(name: "Owner check", slug: "owner-check")
            try await org.create(on: app.db)
            let orgID = try org.requireID()
            let user = User(email: "owner@example.com", name: "Owner")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            let membership = Membership(userID: userID, organizationID: orgID, role: .owner)
            try await membership.create(on: app.db)
            let hasher = try TokenHasher(pepper: "owner-test-pepper")
            func store(_ user: UUID?) async throws -> FluentTokenStore {
                let issuer = try Token(organizationID: orgID, userID: user, name: "issuer-\(UUID())",
                    tokenHash: hasher.generate().hash, scopes: [.admin])
                try await issuer.create(on: app.db)
                return try FluentTokenStore(database: app.db, identity: PublishIdentity(tokenID: issuer.requireID(),
                    userID: user, organizationID: orgID, scopes: [.admin]))
            }
            func allowed(_ store: FluentTokenStore) async throws {
                let target = try Token(organizationID: orgID, name: "target-\(UUID())", tokenHash: hasher.generate().hash, scopes: [.read])
                try await target.create(on: app.db)
                let id = try target.requireID()
                let list = try await store.list(organizationID: orgID)
                XCTAssertTrue(list.contains { $0.id == id })
                try await store.revoke(id: id, organizationID: orgID)
                let saved = try await Token.find(id, on: app.db)
                XCTAssertNotNil(saved?.revokedAt)
            }
            let linked = try await store(userID)
            try await allowed(linked)
            let target = try Token(organizationID: orgID, name: "retained", tokenHash: hasher.generate().hash, scopes: [.read])
            try await target.create(on: app.db)
            let id = try target.requireID()
            for role: MembershipRole? in [.admin, .member, nil] {
                if let role {
                    membership.role = role
                    try await membership.update(on: app.db)
                } else {
                    try await membership.delete(on: app.db)
                }
                do {
                    _ = try await linked.list(organizationID: orgID)
                    XCTFail("Unexpected list for \(String(describing: role))")
                } catch TokenStoreError.notFound {}
                do {
                    try await linked.revoke(id: id, organizationID: orgID)
                    XCTFail("Unexpected revoke for \(String(describing: role))")
                } catch TokenStoreError.notFound {}
                let saved = try await Token.find(id, on: app.db)
                XCTAssertNil(try XCTUnwrap(saved).revokedAt)
            }
            try await allowed(store(nil))
        }
    }

    func testMirrorWritesRequireCurrentOwnerOnlyForLinkedUsers() async throws {
        try await withDB(includeReleases: true) { app in
            let org = try Organization(name: "Owner check", slug: "owner-check")
            try await org.create(on: app.db)
            let orgID = try org.requireID()
            let user = User(email: "owner@example.com", name: "Owner")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            let membership = Membership(userID: userID, organizationID: orgID, role: .owner)
            try await membership.create(on: app.db)
            let hasher = try TokenHasher(pepper: "owner-test-pepper")
            func store(_ user: UUID?) async throws -> FluentMirrorStore {
                let token = try Token(organizationID: orgID, userID: user, name: "mirror-\(UUID())",
                                      tokenHash: hasher.generate().hash, scopes: [.mirrorAdmin])
                try await token.create(on: app.db)
                return try FluentMirrorStore(database: app.db, organizationTokenID: token.requireID())
            }
            let caller = UUID()
            let original = "https://mirror.example.com"
            let changed = "https://changed.example.com"
            func allowed(_ store: FluentMirrorStore) async throws {
                let mirror = try await store.createMirror(org: orgID, caller: caller, name: "up", kind: .registry, upstreamURL: original)
                let updated = try await store.updateMirror(org: orgID, caller: caller, mirrorID: mirror.id, upstreamURL: changed)
                XCTAssertEqual(updated.upstreamURL, changed)
                try await store.deleteMirror(org: orgID, caller: caller, mirrorID: mirror.id)
                let deleted = try await MirrorProfile.find(mirror.id, on: app.db)
                XCTAssertNil(deleted)
            }
            let linked = try await store(userID)
            try await allowed(linked)
            let retained = try await linked.createMirror(org: orgID, caller: caller, name: "retained", kind: .registry, upstreamURL: original)
            for role: MembershipRole? in [.admin, .member, nil] {
                if let role {
                    membership.role = role
                    try await membership.update(on: app.db)
                } else {
                    try await membership.delete(on: app.db)
                }
                await XCTAssertThrowsErrorAsync(try await linked.createMirror(org: orgID, caller: caller, name: "second", kind: .registry, upstreamURL: original)) {
                    XCTAssertEqual($0 as? MirrorStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await linked.updateMirror(org: orgID, caller: caller, mirrorID: retained.id, upstreamURL: changed)) {
                    XCTAssertEqual($0 as? MirrorStoreError, .notFound)
                }
                await XCTAssertThrowsErrorAsync(try await linked.deleteMirror(org: orgID, caller: caller, mirrorID: retained.id)) {
                    XCTAssertEqual($0 as? MirrorStoreError, .notFound)
                }
                let rows = try await MirrorProfile.query(on: app.db).all()
                XCTAssertEqual(rows.map(\.id), [retained.id])
                XCTAssertEqual(rows.first?.upstreamURL, original)
            }
            try await allowed(store(nil))
        }
    }

    private struct RejectUpdatedInvitation: AsyncModelMiddleware {
        func update(model: OperatorInvitation, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.update(model, on: db)
            throw Abort(.conflict)
        }
    }

    func testBusinessDenialsKeepVerifiedPasskeyUseAndConsumeProofOnce() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let (account, _, _, passkey) = try await self.seedSession(app, now: Date(), role: .superadmin)
            let actor = try account.requireID()
            let key = P256.Signing.PrivateKey()
            let credentialID = Data(UUID().uuidString.utf8)
            let publicKey = key.publicKey.x963Representation
            passkey.credentialID = PasskeyController.base64(credentialID)
            passkey.publicKey = Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
                + publicKey.subdata(in: 1..<33) + Data([0x22, 0x58, 0x20]) + publicKey.subdata(in: 33..<65)
            try await passkey.update(on: app.db)
            let token = tokens.generate()
            let session = OperatorSession()
            session.$account.id = actor
            session.tokenHash = token.hash
            session.authenticatedAt = Date()
            session.expiresAt = Date().addingTimeInterval(3600)
            session.idleExpiresAt = Date().addingTimeInterval(600)
            try await session.create(on: app.db)
            let invitation = OperatorInvitation()
            invitation.$issuer.id = actor
            invitation.email = "pending@example.com"
            invitation.role = .support
            invitation.tokenHash = tokens.generate().hash
            invitation.createdAt = Date()
            invitation.expiresAt = Date().addingTimeInterval(1800)
            try await invitation.create(on: app.db)
            let id = try invitation.requireID()
            app.databases.middleware.use(RejectUpdatedInvitation(), on: .psql)
            let cases: [(OperatorSensitiveAction, HTTPResponseStatus)] = [
                (.closePaymentCancellation(operationID: UUID(), reason: "Review"), .notFound),
                (.cancelInvitation(id), .conflict),
                (.cancelInvitation(id), .unauthorized)
            ]
            var previous: Date?
            for (index, entry) in cases.enumerated() {
                let (action, expected) = entry
                let proof = try await self.actionChallenge(app, tokens: tokens, origin: origin, session: token.plaintext,
                    actorID: actor, action: action)
                for replay in [false, true] {
                    _ = try await self.finishSupplyChainAction(app, action: action, challenge: proof, tokens: tokens,
                        origin: origin, actor: actor, session: token.plaintext,
                        key: expected == .unauthorized && !replay ? P256.Signing.PrivateKey() : key,
                        credentialID: credentialID, counter: UInt32(index + (replay ? 2 : 1)), expected: replay ? .unauthorized : expected)
                    let saved = try await OperatorPasskey.find(passkey.id, on: app.db)
                    let row = try XCTUnwrap(saved)
                    XCTAssertEqual(row.signCount, Int64(min(index + 1, 2)))
                    if replay || expected == .unauthorized {
                        XCTAssertEqual(row.lastUsedAt, previous)
                    } else {
                        XCTAssertGreaterThan(try XCTUnwrap(row.lastUsedAt), previous ?? .distantPast)
                        previous = row.lastUsedAt
                    }
                    let pending = try await OperatorInvitation.find(id, on: app.db)
                    XCTAssertNil(try XCTUnwrap(pending).cancelledAt)
                    let cancellations = try await OperatorPaymentCancellation.query(on: app.db).count()
                    XCTAssertEqual(cancellations, 0)
                }
            }
            let denied = try await self.events(app, "operator.action.denied")
            XCTAssertEqual(denied.filter { $0.actorID == actor && $0.outcome == "denied" }.count, 6)
        }
    }
}
