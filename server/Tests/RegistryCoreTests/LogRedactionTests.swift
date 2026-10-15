import Testing
@testable import RegistryCore

struct LogRedactionTests {
    @Test func masksTextAndEncodedCredentials() {
        let redactor = LogRedactor(secrets: ["fixture-secret"])
        let cases = [
            "swr_fixture_token", "Authorization: Bearer opaque", "Cookie: swr_session=opaque",
            "Set-Cookie: opaque", "password=opaque", "passwordHash=opaque", "token_hash=opaque", "pepper: opaque",
            "X-Amz-Signature=opaque", "X-Amz-Credential=opaque",
            "API_KEY=opaque", "api-key: opaque", "apiKey=opaque",
            "S3_SECRET_ACCESS_KEY=opaque", "postgres://user:opaque@db/name", "Basic ZmFrZTpmYWtl",
            "https://storage.example/file?X-Amz-Signature=opaque&X-Amz-Credential=opaque",
            "-----BEGIN PRIVATE KEY-----\nopaque\n-----END PRIVATE KEY-----", "fixture-secret",
            "swr%5Ffixture%5Ftoken", "fixture%2Dsecret",
        ]
        for value in cases {
            let safe = redactor.redact(value)
            #expect(!safe.contains("opaque"), "\(value)")
            #expect(!safe.contains("fixture"), "\(value)")
            #expect(safe.contains(LogRedactor.replacement))
        }
        #expect(redactor.redact("request completed status=200") == "request completed status=200")
        #expect(redactor.redact(String(repeating: "a", count: 64)) == LogRedactor.replacement)
        #expect(redactor.redact("$2b$12$" + String(repeating: "a", count: 53)) == LogRedactor.replacement)
    }

    @Test func auditPayloadRetainsPublicDigestsButMasksCredentialValues() {
        let fingerprint = String(repeating: "a", count: 64)
        let secret = String(repeating: "b", count: 64)
        let redactor = LogRedactor(secrets: [secret, "fixture-secret"])
        #expect(redactor.redact(fingerprint) == LogRedactor.replacement)
        let policy = "requireSignature=true;enforcement=block;allowedSignersCount=2"
        #expect(redactor.redactAuditPayload(policy) == policy)
        #expect(redactor.redactAuditPayload("signer=\(fingerprint)") == "signer=\(fingerprint)")
        for value in [secret, "tokenHash=\(fingerprint)", "swr_fixture_token", "fixture%2Dsecret",
                      "Cookie: opaque", "$2b$12$" + String(repeating: "a", count: 53)] {
            let safe = redactor.redactAuditPayload(value)
            #expect(safe.contains(LogRedactor.replacement))
            #expect(!safe.contains("opaque"))
            #expect(!safe.contains("fixture"))
            #expect(!safe.contains(secret))
        }
    }

    @Test func sensitiveTypesDoNotDescribeSecrets() throws {
        let pepper = "fixture-pepper-do-not-log"
        let password = "fixture-netrc-do-not-log"
        let hasher = try TokenHasher(pepper: pepper)
        let credentials = NetrcMachine(machine: "registry.example", login: "token", password: password)
        #expect(!String(describing: hasher).contains(pepper))
        #expect(!String(reflecting: hasher).contains(pepper))
        #expect(!String(describing: credentials).contains(password))
        #expect(!String(reflecting: credentials).contains(password))
        #expect(!String(reflecting: LogRedactor(secrets: [password])).contains(password))
    }
}
