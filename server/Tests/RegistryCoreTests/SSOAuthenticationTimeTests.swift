import Foundation
import Testing
@testable import RegistryCore

struct SSOAuthenticationTimeTests {
    @Test func rejectsStaleInvalidAndFutureTimesWithoutExtendingProofs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), start = Date(timeIntervalSince1970: 1_799_999_990)
        for value in [Double.nan, Double.infinity, -Double.infinity, -1, 1_799_999_959, 1_800_000_031] {
            #expect(SSOAuthenticationTime.verified(value, startedAt: start, now: now) == nil)
        }
        #expect(SSOAuthenticationTime.verified(1_799_999_960, startedAt: start, now: now) == Date(timeIntervalSince1970: 1_799_999_960))
        #expect(SSOAuthenticationTime.verified(1_800_000_030, startedAt: start, now: now) == now)
        #expect(SSOAuthenticationTime.verified(1_800_000_000, startedAt: now.addingTimeInterval(1), now: now) == nil)
        #expect(SSOAuthenticationTime.verified(1_800_000_000, startedAt: now.addingTimeInterval(-300), now: now) == nil)
        #expect(SSOAuthenticationTime.verified(1_800_000_000, startedAt: Date(timeIntervalSince1970: .nan), now: now) == nil)
        #expect(SSOAuthenticationTime.verified(1_800_000_000, startedAt: start, now: Date(timeIntervalSince1970: .infinity)) == nil)
    }
}
