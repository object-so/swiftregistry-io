import Foundation
import Testing
@testable import RegistryCore

struct ObservationTests {
    @Test func osvIsDisabledUnlessExplicitlyEnabled() {
        #expect(!OSVScanJob.enabled { _ in nil })
        #expect(!OSVScanJob.enabled { _ in "false" })
        #expect(OSVScanJob.enabled { key in key == "OSV_SCAN_ENABLED" ? "true" : nil })
    }
    @Test func resolvedV1V2AndNoNameOnlyFallback() throws {
        let v1 = #"{"object":{"pins":[{"package":"NIO","repositoryURL":"https://github.com/apple/swift-nio.git","state":{"version":"2.0.0"}}]},"version":1}"#
        let v2 = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio.git","state":{"version":"2.0.0"}},{"identity":"branch","kind":"remoteSourceControl","location":"https://github.com/example/branch","state":{"revision":"abc"}}],"version":2}"#
        let expected = [OSVDependency(url: "https://github.com/apple/swift-nio.git", version: "2.0.0")]
        #expect(try OSVDependencies.parse(v1) == expected)
        #expect(try OSVDependencies.parse(v2) == expected)
        #expect(throws: (any Error).self) { try OSVDependencies.parse("{}") }
        #expect(try OSVDependencies.parse(#"{"pins":[],"version":3}"#).isEmpty)
    }
    @Test func signatureUsesExactBodyAndRawSecret() {
        // RFC 4231 test case 1 (HMAC-SHA256).
        #expect(WebhookSignature.header(body: Data("Hi There".utf8), secret: Data(repeating: 0x0b, count: 20)) ==
            "sha256=b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
    }
    @Test func webhookEncryptionIsBoundToWebhookAndDomain() throws {
        let hasher = try TokenHasher(pepper: "observation-fixture")
        let id = UUID(), other = UUID(), secret = Data("a-signing-secret".utf8)
        let sealed = try hasher.sealWebhook(secret, webhookID: id)
        #expect(sealed != secret)
        #expect(try hasher.openWebhook(sealed, webhookID: id) == secret)
        #expect(throws: (any Error).self) { try hasher.openWebhook(sealed, webhookID: other) }
        #expect(throws: (any Error).self) { try hasher.openTOTP(sealed, userID: id) }
    }
    @Test func retryBackoffAndDisableAfterTenFailures() {
        let at = Date(timeIntervalSince1970: 1_798_761_600)
        let hook = OrganizationWebhook(); hook.enabled = true; hook.failureCount = 0
        let delivery = WebhookDelivery()
        for attempt in 1...6 {
            delivery.attempts = attempt
            DeliveryPolicy.failed(delivery, webhook: hook, at: at)
            #expect(delivery.nextAttemptAt == at.addingTimeInterval(60 * pow(2, Double(attempt - 1))))
            #expect(delivery.status == (attempt == 6 ? "failed" : "pending"))
        }
        #expect(hook.enabled)
        for _ in 7...10 { DeliveryPolicy.failed(delivery, webhook: hook, at: at) }
        #expect(!hook.enabled)
        #expect(hook.failureCount == 10)
    }
    @Test func mirrorAdminIsExplicitAndRoleBound() {
        #expect(Permission.tokenGrants([.mirrorAdmin], .mirrorAdmin))
        #expect(!Permission.tokenGrants([.packagePublish, .orgAdmin], .mirrorAdmin))
        #expect(Permission.roleGrants(.owner, .mirrorAdmin))
        #expect(!Permission.roleGrants(.member, .mirrorAdmin))
        #expect(!Permission.tokenGrants([.mirrorAdmin], .packagePublish))
    }
}
