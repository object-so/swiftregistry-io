import Foundation
import XCTest
@testable import RegistryAPI
@testable import RegistryCore

final class SocialLoginConfigurationTests: XCTestCase {
    func testProvidersAreDisabledUnlessExplicitlyConfigured() throws {
        XCTAssertTrue(try SocialLoginClient.configured(environment: [:], tokens: nil).isEmpty)
        XCTAssertTrue(try SocialLoginClient.configured(environment: ["SOCIAL_GITHUB_ENABLED": "false"], tokens: nil).isEmpty)
        let tokens = try TokenHasher(pepper: "social-client-fixture")
        for environment in [
            ["SOCIAL_GITHUB_ENABLED": "TRUE"],
            ["SOCIAL_GITHUB_ENABLED": "true"],
            ["SOCIAL_GITHUB_ENABLED": "true", "SOCIAL_GITHUB_CLIENT_ID": "fixture-client"],
        ] {
            XCTAssertThrowsError(try SocialLoginClient.configured(environment: environment, tokens: tokens))
        }
    }

    func testClientRevisionChangesWithProviderIDOrSecretAndDoesNotDescribeSecrets() throws {
        let tokens = try TokenHasher(pepper: "social-client-fixture")
        let first = try SocialLoginClient(provider: .github, clientID: "fixture-client", secret: "fixture-secret", tokens: tokens)
        let otherID = try SocialLoginClient(provider: .github, clientID: "other-client", secret: "fixture-secret", tokens: tokens)
        let otherSecret = try SocialLoginClient(provider: .github, clientID: "fixture-client", secret: "other-secret", tokens: tokens)
        let otherProvider = try SocialLoginClient(provider: .google, clientID: "fixture-client", secret: "fixture-secret", tokens: tokens)
        XCTAssertTrue(Checksum.isSHA256Hex(first.revision))
        XCTAssertEqual(Set([first.revision, otherID.revision, otherSecret.revision, otherProvider.revision]).count, 4)
        XCTAssertFalse(String(describing: first).contains("fixture-secret"))
        XCTAssertFalse(String(reflecting: first).contains("fixture-secret"))
        XCTAssertThrowsError(try SocialLoginClient(provider: .github, clientID: "", secret: "fixture-secret", tokens: tokens))
        XCTAssertThrowsError(try SocialLoginClient(provider: .github, clientID: "fixture-client", secret: "bad\nsecret", tokens: tokens))
    }

    func testSecretFileTakesPrecedenceAndIsIncludedInLogRedaction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("social-client-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("secret")
        try Data("fixture-file-secret\n".utf8).write(to: file)
        let environment = ["SOCIAL_GITHUB_ENABLED": "true", "SOCIAL_GITHUB_CLIENT_ID": "fixture-client",
                           "SOCIAL_GITHUB_CLIENT_SECRET": "fixture-environment-secret", "SOCIAL_GITHUB_CLIENT_SECRET_FILE": file.path]
        let clients = try SocialLoginClient.configured(environment: environment, tokens: TokenHasher(pepper: "social-client-fixture"))
        XCTAssertEqual(clients[.github]?.secret, "fixture-file-secret")
        XCTAssertFalse(RegistryLogging.redactor(environment: environment).redact("error fixture-file-secret").contains("fixture-file-secret"))
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try SocialLoginClient.configured(environment: environment, tokens: TokenHasher(pepper: "social-client-fixture")))
    }
}
