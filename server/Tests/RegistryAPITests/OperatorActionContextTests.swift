import Foundation
@testable import RegistryAPI
import RegistryCore
import XCTest

final class OperatorActionContextTests: XCTestCase {
    static var actions: [OperatorSensitiveAction] {
        [
            .invite(email: "target@external.example", role: .support),
            .cancelInvitation(UUID()),
            .changeRole(operatorID: UUID(), role: .support, grant: true, reason: "Fixture"),
            .changeRole(operatorID: UUID(), role: .support, grant: false, reason: "Fixture"),
            .exportAudit(reason: "Fixture"),
            .releaseQuarantine(releaseID: UUID(), quarantined: true, reason: "Fixture"),
            .releaseQuarantine(releaseID: UUID(), quarantined: false, reason: "Fixture"),
            .closePaymentCancellation(operationID: UUID(), reason: "Fixture"),
            .cancelPayment(attemptID: UUID(), amount: 100, expectedBalance: 900, reason: "Fixture"),
            .activateTrustedPublisher(registrationID: UUID(), epoch: UUID(), reason: "Fixture"),
            .approveSupplyChainException(.init(candidateID: UUID(), reportRevision: UUID(), source: .osv,
                identifier: "OSV-1", expiresAtEpochSeconds: Int(Date().addingTimeInterval(900).timeIntervalSince1970)), reason: "Fixture"),
            .revokeSupplyChainException(exceptionID: UUID(), reason: "Fixture"),
        ]
    }

    func testSensitiveActionDeadlinesAndWireBoundaries() throws {
        let actor = UUID(), now = Date()
        let hash = String(repeating: "a", count: 64)
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actions = Self.actions
        XCTAssertEqual(Set(actions.map(\.key)), Set(OperatorActionKey.allCases))
        for action in actions {
            let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now)
            XCTAssertTrue(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now.addingTimeInterval(299)))
            if action.key != .invite {
                XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action,
                    now: now.addingTimeInterval(300)), action.key.rawValue)
            }
            let payload = try JSONEncoder().encode(action)
            XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload), action)
            var fields = try JSONDecoder().decode([String: String].self, from: payload)
            fields["organizationID"] = UUID().uuidString
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(fields)), action.key.rawValue)
            fields["organizationID"] = nil
            if action.key == .invite || action.key == .cancelInvitation {
                fields["reason"] = "Unexpected"
            } else {
                if action.key != .exportAudit {
                    fields["reason"] = nil
                    XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(fields)), action.key.rawValue)
                }
                fields["reason"] = " Invalid"
            }
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(fields)), action.key.rawValue)
        }
    }

    func testTrustedPublisherApprovalBindsRegistrationRevisionAndReason() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actor = UUID(), id = UUID(), epoch = UUID()
        let hash = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.activateTrustedPublisher(registrationID: id, epoch: epoch, reason: "Repository verified")
        let payload = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload), action)
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action)
        XCTAssertTrue(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action))
        let altered: [OperatorSensitiveAction] = [
            .activateTrustedPublisher(registrationID: UUID(), epoch: epoch, reason: "Repository verified"),
            .activateTrustedPublisher(registrationID: id, epoch: UUID(), reason: "Repository verified"),
            .activateTrustedPublisher(registrationID: id, epoch: epoch, reason: "Different reason"),
        ]
        for candidate in altered {
            XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: candidate))
        }
        var fields = try JSONDecoder().decode([String: String].self, from: payload)
        fields.removeValue(forKey: "epoch")
        XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(fields)))
    }

    func testSupplyChainExceptionProofBindsCandidateReportFindingAndExpiration() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actor = UUID(), candidate = UUID(), revision = UUID()
        let hash = String(repeating: "a", count: 64), expires = 1_800_000_000
        let approval = SupplyChainExceptionApproval(candidateID: candidate, reportRevision: revision, source: .osv,
            identifier: "OSV-1", expiresAtEpochSeconds: expires)
        let action = OperatorSensitiveAction.approveSupplyChainException(approval, reason: "Reviewed risk")
        let encoded = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: encoded), action)
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action)
        let fields = try JSONDecoder().decode([String: String].self, from: encoded)
        for (key, value) in [("candidateID", UUID().uuidString), ("reportRevision", UUID().uuidString),
                             ("identifier", "OSV-2"), ("expiresAtEpochSeconds", String(expires + 1)), ("source", "cyclonedx")] {
            var changed = fields
            changed[key] = value
            let altered = try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(changed))
            XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: altered))
        }
    }

    func testRoleChangeProofBindsOperationTargetRoleAndReason() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actor = UUID(), subject = UUID(), now = Date()
        let hash = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.changeRole(operatorID: subject, role: .support, grant: true, reason: "Approved rotation")
        let payload = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload), action)
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now)
        XCTAssertTrue(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now))
        for altered: OperatorSensitiveAction in [
            .changeRole(operatorID: subject, role: .support, grant: true, reason: "Different reason"),
            .changeRole(operatorID: subject, role: .support, grant: false, reason: "Approved rotation"),
            .changeRole(operatorID: subject, role: .superadmin, grant: true, reason: "Approved rotation"),
            .changeRole(operatorID: actor, role: .support, grant: true, reason: "Approved rotation"),
        ] {
            XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: altered, now: now))
        }
        var fields = try JSONDecoder().decode([String: String].self, from: payload)
        for reason in ["", "  ", "line\nbreak", String(repeating: "a", count: 501)] {
            fields["reason"] = reason
            let invalid = try JSONEncoder().encode(fields)
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: invalid))
        }
    }

    func testAvailableActionsDenyEmptyAndNonAdministrativeRoleCombinations() {
        let nonAdministrative = OperatorRole.allCases.filter { $0 != .superadmin }
        for roles: [OperatorRole] in [[]] + nonAdministrative.map({ [$0] }) + [nonAdministrative] {
            let actor = OperatorActor(id: UUID(), email: "operator@example.test", name: "Operator", roles: roles)
            let expected: [OperatorActionKey] = roles.contains(.security) ? [.quarantineRelease, .restoreRelease] : []
            XCTAssertEqual(OperatorAuthController.LoginResult(account: actor).allowedActions, expected)
            XCTAssertEqual(OperatorAuthController.LoginResult(account: actor, trustedPublishingEnabled: true).allowedActions, expected)
        }
        let actor = OperatorActor(id: UUID(), email: "operator@example.test", name: "Operator", roles: [.auditor, .superadmin])
        XCTAssertEqual(OperatorAuthController.LoginResult(account: actor).allowedActions, [.invite, .cancelInvitation, .grantRole, .revokeRole, .exportAudit, .quarantineRelease, .restoreRelease, .cancelPayment, .closePaymentCancellation, .approveSupplyChainException, .revokeSupplyChainException])
        XCTAssertTrue(OperatorAuthController.LoginResult(account: actor, trustedPublishingEnabled: true)
            .allowedActions.contains(.activateTrustedPublisher))
    }

    func testClosureProofBindsOperationAndReason() throws {
        let id = UUID(), actor = UUID(), hash = String(repeating: "a", count: 64)
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let action = OperatorSensitiveAction.closePaymentCancellation(operationID: id, reason: "Reviewed")
        XCTAssertEqual(action.subjectID, id)
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: Date())
        XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin,
            action: .closePaymentCancellation(operationID: UUID(), reason: "Reviewed")))
        XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin,
            action: .closePaymentCancellation(operationID: id, reason: "Changed")))
    }

    func testPaymentCancellationProofBindsAmountAndBalance() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actor = UUID(), attempt = UUID(), hash = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.cancelPayment(attemptID: attempt, amount: 100, expectedBalance: 900, reason: "Approved refund")
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action)
        let payload = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload), action)
        for (amount, balance) in [(99, 900), (100, 901)] {
            XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin,
                action: .cancelPayment(attemptID: attempt, amount: amount, expectedBalance: balance, reason: "Approved refund")))
        }
        var fields = try JSONDecoder().decode([String: String].self, from: payload)
        for invalid in ["0", "0100", "901", "-1"] {
            fields["amount"] = invalid
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: JSONEncoder().encode(fields)))
        }
    }

    func testAuditExportProofBindsReasonAndRejectsInvalidWirePayload() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let actor = UUID(), now = Date(), hash = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.exportAudit(reason: "Incident review")
        let context = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now)
        let encoded = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: encoded), action)
        XCTAssertTrue(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now))
        XCTAssertFalse(context.matches(operatorID: actor, sessionHash: hash, origin: origin, action: .exportAudit(reason: "Different reason"), now: now))
        for fields in [["kind": "exportAudit"], ["kind": "exportAudit", "reason": ""],
                       ["kind": "exportAudit", "reason": "Incident review", "limit": "10000"]] {
            let payload = try JSONEncoder().encode(fields)
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload))
        }
    }

    func testSensitiveActionReasonRejectsRecognizableCredentials() throws {
        for reason in ["Incident review swr_fake_test_credential", "Incident review Bearer synthetic-example",
                       "Incident review token=synthetic-example",
                       "Reviewed https://example.test/?X-Amz-Signature=synthetic-example"] {
            let fields = ["kind": "exportAudit", "reason": reason]
            let payload = try JSONEncoder().encode(fields)
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload))
        }

        let checksum = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.exportAudit(reason: "Confirmed review? Audit & recovery. See https://example.test/?view=all and checksum \(checksum).")
        let payload = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: payload), action)
    }

    func testActionsUseFlatKindAndNamedTargets() throws {
        let invite = OperatorSensitiveAction.invite(email: "target@external.example", role: .support)
        let invitationID = UUID(), cancel = OperatorSensitiveAction.cancelInvitation(invitationID)
        let inviteJSON = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(invite))
        XCTAssertEqual(inviteJSON, ["kind": "invite", "email": "target@external.example", "role": "support"])
        let cancelJSON = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(cancel))
        XCTAssertEqual(cancelJSON, ["kind": "cancelInvitation", "invitationID": invitationID.uuidString])
        let input = Data(#"{"kind":"invite","email":"target@external.example","role":"support"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: input), invite)
        let cancelInput = try JSONSerialization.data(withJSONObject: ["kind": "cancelInvitation", "invitationID": invitationID.uuidString])
        XCTAssertEqual(try JSONDecoder().decode(OperatorSensitiveAction.self, from: cancelInput), cancel)
    }

    func testActionsRejectAmbiguousUnknownAndInvalidTargets() {
        for json in [
            #"{"kind":"unknown"}"#,
            #"{"kind":"invite","email":"target@external.example"}"#,
            #"{"kind":"invite","email":"target@external.example","role":"unsupported"}"#,
            #"{"kind":"invite","email":"Target@external.example","role":"support"}"#,
            #"{"kind":"invite","email":"not-an-email","role":"support"}"#,
            #"{"kind":"invite","email":"target@external.example","role":"support","invitationID":"00000000-0000-0000-0000-000000000000"}"#,
            #"{"kind":"invite","email":"target@external.example","role":"support","extra":"ignored?"}"#,
            #"{"kind":"cancelInvitation","invitationID":"malformed"}"#,
            #"{"kind":"cancelInvitation","invitationID":null}"#,
            #"{"kind":"cancelInvitation","invitationID":"00000000-0000-0000-0000-000000000000","role":"support"}"#,
        ] {
            XCTAssertThrowsError(try JSONDecoder().decode(OperatorSensitiveAction.self, from: Data(json.utf8)))
        }
    }

    func testActionCannotMoveBetweenActorSessionOriginTargetRoleOrDeadline() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true), actor = UUID(), now = Date()
        let hash = String(repeating: "a", count: 64)
        let action = OperatorSensitiveAction.invite(email: "target@external.example", role: .support)
        let value = try OperatorActionContext(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now)
        XCTAssertTrue(value.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: now))
        XCTAssertFalse(value.matches(operatorID: UUID(), sessionHash: hash, origin: origin, action: action, now: now))
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: String(repeating: "b", count: 64), origin: origin, action: action, now: now))
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: hash, origin: origin, action: .invite(email: "target@external.example", role: .superadmin), now: now))
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: hash, origin: origin, action: .invite(email: "other@external.example", role: .support), now: now))
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: hash, origin: origin, action: .cancelInvitation(UUID()), now: now))
        let otherOrigin = try OperatorOrigin("https://other.example.com", production: true)
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: hash, origin: otherOrigin, action: action, now: now))
        XCTAssertFalse(value.matches(operatorID: actor, sessionHash: hash, origin: origin, action: action, now: value.expiresAt))
    }

    func testInvalidSessionAndNonCanonicalInviteAreRejected() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        XCTAssertThrowsError(try OperatorActionContext(operatorID: UUID(), sessionHash: "invalid", origin: origin,
                                                       action: .cancelInvitation(UUID())))
        XCTAssertThrowsError(try OperatorActionContext(operatorID: UUID(), sessionHash: String(repeating: "a", count: 64), origin: origin,
                                                       action: .invite(email: "Target@external.example", role: .support)))
    }
}
