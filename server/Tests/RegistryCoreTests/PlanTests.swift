import XCTest
@testable import RegistryCore

final class PlanTests: XCTestCase {
    func testLimits() {
        XCTAssertEqual(PlanTier.free.limits, PlanLimits(privatePackages: 0, storageBytes: 1_000_000_000,
            transferBytes: 10_000_000_000, overagePerGBWon: nil, sso: false))
        XCTAssertEqual(PlanTier.pro.limits, PlanLimits(privatePackages: 10, storageBytes: 10_000_000_000,
            transferBytes: 100_000_000_000, overagePerGBWon: 100, sso: false))
        XCTAssertEqual(PlanTier.enterprise.limits, PlanLimits(privatePackages: nil, storageBytes: nil,
            transferBytes: nil, overagePerGBWon: nil, sso: true))
    }

    func testOverageRoundsUpDecimalGB() {
        let cases: [(Int64, Int)] = [(99_999_999_999, 0), (100_000_000_000, 0),
                                     (100_000_000_001, 100), (101_000_000_000, 100), (101_000_000_001, 200)]
        for (bytes, won) in cases {
            XCTAssertEqual(PlanTier.overageWon(transferBytes: bytes, limits: PlanTier.pro.limits), won)
        }
        XCTAssertEqual(PlanTier.overageWon(transferBytes: Int64.max, limits: PlanTier.free.limits), 0)
        XCTAssertEqual(PlanTier.overageWon(transferBytes: Int64.max, limits: PlanTier.enterprise.limits), 0)
    }

    func testEntitlementsAtBoundaries() {
        XCTAssertFalse(EntitlementCheck.allowsPublish(limits: PlanTier.free.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 0, storageBytes: 0))
        XCTAssertTrue(EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 9, storageBytes: 0))
        XCTAssertFalse(EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 10, storageBytes: 0))
        XCTAssertTrue(EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: false, privatePackageCount: 10, storageBytes: 0))
        for bytes in [Int64(1_000_000_000), Int64(1_000_000_001)] {
            XCTAssertFalse(EntitlementCheck.allowsPublish(limits: PlanTier.free.limits, isPrivate: false,
                isNewPackage: true, privatePackageCount: 0, storageBytes: bytes))
        }
    }

    func testEntitlementEndsWithPaidPeriodOrPastDueGrace() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func sub(_ status: SubscriptionStatus, endsIn seconds: TimeInterval) -> OrganizationSubscription {
            return OrganizationSubscription(organizationID: UUID(), tier: .pro, status: status, customerKey: String(repeating: "k", count: 32),
                                             currentPeriodStart: now.addingTimeInterval(-86_400), currentPeriodEnd: now.addingTimeInterval(seconds))
        }
        XCTAssertEqual(sub(.active, endsIn: 60).effectiveTier(now: now), .pro)
        XCTAssertEqual(sub(.pastDue, endsIn: 60).effectiveTier(now: now), .pro)
        XCTAssertEqual(sub(.pastDue, endsIn: 0).effectiveTier(now: now), .pro)
        XCTAssertEqual(sub(.active, endsIn: -1).effectiveTier(now: now), .free)
        XCTAssertEqual(sub(.canceled, endsIn: 60).effectiveTier(now: now), .pro)
        XCTAssertEqual(sub(.canceled, endsIn: 0).effectiveTier(now: now), .free)
        XCTAssertEqual(sub(.pastDue, endsIn: -3 * 86_400 + 1).effectiveTier(now: now), .pro)
        XCTAssertEqual(sub(.pastDue, endsIn: -3 * 86_400).effectiveTier(now: now), .free)
    }

    func testIncomingArtifactCountsTowardStorageLimit() {
        let pro = PlanTier.pro.limits
        XCTAssertTrue(EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                     storageBytes: 9_000_000_000, incomingBytes: 1_000_000_000))
        XCTAssertFalse(EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                      storageBytes: 9_000_000_000, incomingBytes: 1_000_000_001))
        XCTAssertFalse(EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                      storageBytes: 1, incomingBytes: .max))
    }
}
