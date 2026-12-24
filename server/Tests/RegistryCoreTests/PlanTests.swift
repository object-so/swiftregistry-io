import Foundation
import Testing
@testable import RegistryCore

struct PlanTests {
    @Test
    func testLimits() {
        #expect(PlanTier.free.limits == PlanLimits(privatePackages: 0, storageBytes: 1_000_000_000,
            transferBytes: 10_000_000_000, overagePerGBWon: nil, sso: false))
        #expect(PlanTier.pro.limits == PlanLimits(privatePackages: 10, storageBytes: 10_000_000_000,
            transferBytes: 100_000_000_000, overagePerGBWon: 100, sso: false))
        #expect(PlanTier.enterprise.limits == PlanLimits(privatePackages: nil, storageBytes: nil,
            transferBytes: nil, overagePerGBWon: nil, sso: true))
    }

    @Test
    func overageRoundsUpDecimalGB() {
        let cases: [(Int64, Int)] = [(99_999_999_999, 0), (100_000_000_000, 0),
                                     (100_000_000_001, 100), (101_000_000_000, 100), (101_000_000_001, 200)]
        for (bytes, won) in cases {
            #expect(PlanTier.overageWon(transferBytes: bytes, limits: PlanTier.pro.limits) == won)
        }
        #expect(PlanTier.overageWon(transferBytes: Int64.max, limits: PlanTier.free.limits) == 0)
        #expect(PlanTier.overageWon(transferBytes: Int64.max, limits: PlanTier.enterprise.limits) == 0)
    }

    @Test
    func entitlementsAtBoundaries() {
        #expect(!EntitlementCheck.allowsPublish(limits: PlanTier.free.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 0, storageBytes: 0))
        #expect(EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 9, storageBytes: 0))
        #expect(!EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: true, privatePackageCount: 10, storageBytes: 0))
        #expect(EntitlementCheck.allowsPublish(limits: PlanTier.pro.limits, isPrivate: true,
            isNewPackage: false, privatePackageCount: 10, storageBytes: 0))
        for bytes in [Int64(1_000_000_000), Int64(1_000_000_001)] {
            #expect(!EntitlementCheck.allowsPublish(limits: PlanTier.free.limits, isPrivate: false,
                isNewPackage: true, privatePackageCount: 0, storageBytes: bytes))
        }
    }

    @Test
    func entitlementEndsWithPaidPeriodOrPastDueGrace() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func sub(_ status: SubscriptionStatus, endsIn seconds: TimeInterval) -> OrganizationSubscription {
            return OrganizationSubscription(organizationID: UUID(), tier: .pro, status: status, customerKey: String(repeating: "k", count: 32),
                                             currentPeriodStart: now.addingTimeInterval(-86_400), currentPeriodEnd: now.addingTimeInterval(seconds))
        }
        #expect(sub(.active, endsIn: 60).effectiveTier(now: now) == .pro)
        #expect(sub(.pastDue, endsIn: 60).effectiveTier(now: now) == .pro)
        #expect(sub(.pastDue, endsIn: 0).effectiveTier(now: now) == .pro)
        #expect(sub(.active, endsIn: -1).effectiveTier(now: now) == .free)
        #expect(sub(.canceled, endsIn: 60).effectiveTier(now: now) == .pro)
        #expect(sub(.canceled, endsIn: 0).effectiveTier(now: now) == .free)
        #expect(sub(.pastDue, endsIn: -3 * 86_400 + 1).effectiveTier(now: now) == .pro)
        #expect(sub(.pastDue, endsIn: -3 * 86_400).effectiveTier(now: now) == .free)
    }

    @Test
    func incomingArtifactCountsTowardStorageLimit() {
        let pro = PlanTier.pro.limits
        #expect(EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                     storageBytes: 9_000_000_000, incomingBytes: 1_000_000_000))
        #expect(!EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                      storageBytes: 9_000_000_000, incomingBytes: 1_000_000_001))
        #expect(!EntitlementCheck.allowsPublish(limits: pro, isPrivate: false, isNewPackage: false, privatePackageCount: 0,
                                                      storageBytes: 1, incomingBytes: .max))
    }
}
