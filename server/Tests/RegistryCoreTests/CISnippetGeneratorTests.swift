import Foundation
import Testing
@testable import RegistryCore

@Suite("CI 스니펫 생성기")
struct CISnippetGeneratorTests {
    private func input(_ auth: CIAuthMode = .registryToken, platform: CIPlatform = .gitHubActions,
                       scope: String? = nil, tenant: String? = nil,
                       signing: CISigningOptions? = nil) throws -> CISnippetInput {
        try CISnippetInput(platform: platform, authMode: auth, registryURL: "https://registry.example.com/api/swift/",
                           scope: scope, tenant: tenant, signing: signing)
    }

    @Test(arguments: ["", "http://registry.example.com", "relative", "https://user:pass@registry.example.com",
                      "https://registry.example.com?token=secret", "https://registry.example.com#fragment"])
    func rejectsBadURL(_ url: String) {
        #expect(throws: (any Error).self) {
            try CISnippetInput(platform: .gitHubActions, authMode: .registryToken, registryURL: url)
        }
    }

    @Test(arguments: ["\n", "'", "\"", "$(whoami)", "${{ secrets.INJECT }}", "`id`", "#", ": "])
    func rejectsInjection(_ payload: String) {
        #expect(throws: (any Error).self) { try input(scope: "acme" + payload) }
        #expect(throws: (any Error).self) { try input(tenant: "acme" + payload) }
        #expect(throws: (any Error).self) {
            try CISigningOptions(certificatePath: "cert" + payload, keyPath: "key.der")
        }
        #expect(throws: (any Error).self) {
            try CISigningOptions(certificatePath: "cert.der", keyPath: "key" + payload)
        }
        #expect(throws: (any Error).self) {
            try CISnippetInput(platform: .gitHubActions, authMode: .registryToken,
                               registryURL: "https://registry.example.com/" + payload)
        }
    }

    @Test
    func contradictorySigning() {
        // 내려받은 패키지의 서명 검증은 게시용 인증서·키 없이도 켤 수 있다.
        #expect(throws: Never.self) { try CISigningOptions(verificationEnabled: true) }
        #expect(throws: CISnippetError.self) { try CISigningOptions(certificatePath: "cert.der") }
        #expect(throws: CISnippetError.self) { try CISigningOptions(keyPath: "key.der") }
        #expect(throws: CISnippetError.self) { try CISigningOptions(certificatePath: "", keyPath: "key.der") }
        #expect(throws: CISnippetError.self) { try CISigningOptions(certificatePath: "cert.der", keyPath: "") }
        #expect(throws: (any Error).self) { try input(scope: "") }
        #expect(throws: CISnippetError.self) { try input(tenant: "") }
    }

    @Test(arguments: [CIPlatform.ghes, .jenkins, .gitLabCI, .bitrise, .fastlane, .xcodeCloud])
    func unsupported(_ platform: CIPlatform) throws {
        let request = try input(platform: platform)
        #expect(throws: CISnippetError.notSupportedYet(platform)) { try CISnippetGenerator.generate(request) }
    }

    @Test(arguments: [CIAuthMode.registryToken, .netrcData])
    func gitHubActions(_ auth: CIAuthMode) throws {
        let signing = try CISigningOptions(certificatePath: "./certs/signing.der", keyPath: "/run/signing-key.der",
                                           verificationEnabled: true)
        let request = try input(auth, scope: "Acme", tenant: "My-Org", signing: signing)
        let result = try CISnippetGenerator.generate(request)
        #expect(result == (try CISnippetGenerator.generate(request)))
        #expect(result.fileName == ".github/workflows/swift-registry.yml")
        #expect(result.format == .yaml)
        #expect(!result.caveats.isEmpty)
        let body = result.body
        #expect(body.contains("permissions:\n  contents: read"))
        #expect(body.contains("actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"))
        #expect(body.contains("persist-credentials: false"))
        #expect(body.contains("swift package-registry set --scope \"$REGISTRY_SCOPE\" \"$REGISTRY_URL\""))
        #expect(body.contains("REGISTRY_SCOPE: 'acme'"))
        #expect(body.contains("REGISTRY_TENANT: 'my-org'"))
        #expect(body.contains("--enable-signature-validation --resolver-signing-entity-checking strict resolve"))
        #expect(body.contains("test -r \"$SIGNING_CERTIFICATE_PATH\""))
        #expect(body.contains("swiftregistry doctor"))
        #expect(body.contains("swiftregistry mirror check --deny-public-host\n"))
        #expect(body.contains("if: always()"))
        let secret = auth == .registryToken ? "SWIFTPM_REGISTRY_TOKEN" : "SWIFTPM_NETRC_DATA"
        #expect(body.contains("${{ secrets.\(secret) }}"))
        #expect(!body.contains("--token \""))
        #expect(!body.contains("set -x"))
        if auth == .registryToken {
            #expect(body.contains("| swiftregistry login --registry \"$REGISTRY_URL\" --token-stdin > /dev/null"))
            #expect(!body.contains("secrets.SWIFTPM_NETRC_DATA"))
        } else {
            #expect(body.contains("chmod 600 \"$netrc_file\""))
            // netrc 만으로는 SwiftPM 이 토큰 인증을 고르지 않는다 — registries.json 에 선언한다.
            #expect(body.contains("          REGISTRY_AUTH_HOST: 'registry.example.com'\n"))
            #expect(body.contains("jq --arg host \"$REGISTRY_AUTH_HOST\" '.authentication[$host] = {\"type\": \"token\"}'"))
            #expect(!body.contains("secrets.SWIFTPM_REGISTRY_TOKEN"))
        }
        // 사용자 입력은 env의 따옴표로 감싼 scalar에 한 번만 배치한다.
        for value in [request.registryURL, "acme", "my-org", "./certs/signing.der", "/run/signing-key.der"] {
            #expect(body.components(separatedBy: value).count == 2)
        }
        #expect(body.contains("    env:\n      REGISTRY_URL:"))
        #expect(body.contains("    steps:\n      - uses:"))
        #expect(body.contains("\n      - name: Authenticate registry\n        shell: bash\n        env:"))
        #expect(body.contains("\n      - name: Resolve with signing verification options\n"))
    }

    @Test
    func defaultScopeAndVerificationOff() throws {
        let result = try CISnippetGenerator.generate(input(.netrcData))
        #expect(result.body.contains("swift package-registry set \"$REGISTRY_URL\""))
        #expect(!result.body.contains("--scope"))
        #expect(!result.body.contains("SIGNING_KEY_PATH"))
        // 스니펫은 SwiftPM 의 기본값(서명 검증 켬)을 낮추지 않는다.
        #expect(!result.body.contains("--disable-signature-validation"))
        #expect(result.body.contains("          swift package resolve\n"))
        // 시크릿을 쓰는 워크플로다: 수동 실행을 두지 않고, 배포 브랜치를 제한할 수 있는 환경을 쓴다.
        #expect(result.body.contains("on:\n  push:\n    branches: [main]\npermissions:"))
        #expect(!result.body.contains("workflow_dispatch"))
        #expect(result.body.contains("    runs-on: ubuntu-latest\n    environment: swift-registry\n"))
        #expect(result.caveats.contains { $0.contains("자격 증명을 읽을 수 있습니다") })
    }

    @Test
    func packagePath() throws {
        let request = try CISnippetInput(platform: .gitHubActions, authMode: .registryToken,
                                         registryURL: "https://registry.example.com", packagePath: "server")
        let body = try CISnippetGenerator.generate(request).body
        #expect(body.contains("    defaults:\n      run:\n        working-directory: 'server'\n    env:\n"))
        for path in ["/etc", "../outside", "a/../../b", "-x", "a b", "a'b", "$(id)", ""] {
            #expect(throws: CISnippetError.self) {
                try CISnippetInput(platform: .gitHubActions, authMode: .registryToken,
                                   registryURL: "https://registry.example.com", packagePath: path)
            }
        }
    }
}
