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
        // 스코프 규칙 위반도 «그 밖의 입력»이 아니라 스코프로 알린다(화면이 그 문구를 고른다).
        for scope in ["", "bad--scope", "-lead"] {
            #expect(throws: CISnippetError.invalidInput(.scope, "스코프")) {
                try CISnippetInput(platform: .jenkins, authMode: .registryToken, registryURL: "https://registry.example.com", scope: scope)
            }
        }
    }

    /// 플랫폼 × 인증 방식의 출력을 `Fixtures/ci/` 의 파일과 글자 단위로 대조한다. 의도한 변경이면
    /// `UPDATE_CI_SNIPPET_FIXTURES=1` 로 다시 만든 뒤 diff 를 읽고 커밋한다.
    @Test(arguments: CIPlatform.allCases, [CIAuthMode.registryToken, .netrcData])
    func golden(_ platform: CIPlatform, _ auth: CIAuthMode) throws {
        // 토큰 방식은 모든 선택 입력을 채우고, netrc 방식은 필수 입력만 둔다.
        let request = auth == .registryToken
            ? try CISnippetInput(platform: platform, authMode: auth, registryURL: "https://registry.example.com:8443/api",
                                 scope: "acme", tenant: "my-org", packagePath: "Packages/App",
                                 signing: CISigningOptions(certificatePath: "certs/signer.der", keyPath: "certs/signer.key",
                                                           // Xcode Cloud 는 서명 주체 검사를 강제할 수 없어 그 입력을 거부한다.
                                                           verificationEnabled: platform != .xcodeCloud))
            : try CISnippetInput(platform: platform, authMode: auth, registryURL: "https://registry.example.com")
        let snippets = try CISnippetGenerator.generate(request)
        #expect(snippets.count == 1)
        for (index, snippet) in snippets.enumerated() {
            let suffix = index == 0 ? "" : "-\(index + 1)"
            let name = "\(platform.rawValue)-\(auth.rawValue)\(suffix).\(snippet.format.rawValue)"
            let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ci/\(name)")
            if ProcessInfo.processInfo.environment["UPDATE_CI_SNIPPET_FIXTURES"] == "1" {
                try FileManager.default.createDirectory(at: fixture.deletingLastPathComponent(), withIntermediateDirectories: true)
                try snippet.body.write(to: fixture, atomically: true, encoding: .utf8)
            }
            #expect(try String(contentsOf: fixture, encoding: .utf8) == snippet.body, "\(name)")
            #expect(!snippet.body.contains("--disable-signature-validation"))
            #expect(!snippet.caveats.isEmpty)
        }

        // 완료 기준의 세 요소: 시크릿 참조, 서명 경로, 공개 호스트 검사. 시크릿 값이 들어갈 자리는 없다.
        let body = snippets.map(\.body).joined(separator: "\n")
        let secret = auth == .registryToken ? "SWIFTPM_REGISTRY_TOKEN" : "SWIFTPM_NETRC_DATA"
        #expect(body.contains(secret))
        if platform == .xcodeCloud {
            #expect(body.contains("ln \"$registry_credentials/netrc\" \"$HOME/.netrc\""))
        } else {
            #expect(!body.contains("$HOME/.netrc"))
            #expect(body.contains("--netrc-file \"$registry_credentials/netrc\""))
        }
        #expect(body.contains("swiftregistry mirror check --deny-public-host"))
        if auth == .registryToken {
            #expect(body.contains("certs/signer.der") && body.contains("certs/signer.key"))
        }
    }

    /// Xcode Cloud: 스크립트 하나가 프로젝트 옆의 `ci_scripts` 에 놓이고, 인증이 보장되지 않음을 먼저 알린다.
    @Test
    func xcodeCloudSingleScript() throws {
        let request = try CISnippetInput(platform: .xcodeCloud, authMode: .registryToken,
                                         registryURL: "https://registry.example.com", xcodeProjectPath: "Apps/iOS")
        let snippets = try CISnippetGenerator.generate(request)
        #expect(snippets.map(\.fileName) == ["Apps/iOS/ci_scripts/ci_post_clone.sh"])
        // 프로젝트 디렉터리를 주지 않으면 저장소 루트다 — 패키지 경로가 스크립트의 위치를 바꾸지 않는다.
        let atRoot = try CISnippetInput(platform: .xcodeCloud, authMode: .registryToken,
                                        registryURL: "https://registry.example.com", packagePath: "Packages/Kit")
        #expect(try CISnippetGenerator.generate(atRoot).map(\.fileName) == ["ci_scripts/ci_post_clone.sh"])
        let rootBody = try CISnippetGenerator.generate(atRoot)[0].body
        #expect(!rootBody.contains("Packages/Kit") && !rootBody.contains("PACKAGE_PATH"))
        #expect(snippets[0].body.contains("swiftregistry login"))
        #expect(snippets[0].body.contains("swiftregistry mirror check --deny-public-host"))
        #expect(!snippets[0].body.contains(" resolve"))
        #expect(snippets[0].caveats.first?.code == "common.toolchain")
        #expect(snippets[0].caveats.contains { $0.code == "xcodecloud.authNotGuaranteed" && $0.message.contains("인증은 보장되지 않습니다") })
    }

    /// 패키지와 Xcode 프로젝트가 다른 디렉터리에 있으면 스크립트는 프로젝트 옆에 놓이고 거기서 돈다.
    @Test
    func xcodeCloudUsesTheProjectPath() throws {
        let request = try CISnippetInput(platform: .xcodeCloud, authMode: .registryToken,
                                         registryURL: "https://registry.example.com", packagePath: "Packages/App",
                                         xcodeProjectPath: "Apps/iOS")
        let snippet = try #require(try CISnippetGenerator.generate(request).first)
        #expect(snippet.fileName == "Apps/iOS/ci_scripts/ci_post_clone.sh")
        #expect(snippet.body.contains("XCODE_PROJECT_PATH='Apps/iOS'\n"))
        #expect(snippet.body.contains("cd \"$XCODE_PROJECT_PATH\"\n"))
        #expect(!snippet.body.contains("PACKAGE_PATH='"))
        #expect(throws: CISnippetError.self) {
            try CISnippetInput(platform: .xcodeCloud, authMode: .registryToken, registryURL: "https://registry.example.com",
                               xcodeProjectPath: "../outside")
        }
    }

    @Test
    func xcodeCloudRejectsUnenforceableVerification() throws {
        let request = try CISnippetInput(platform: .xcodeCloud, authMode: .registryToken,
                                         registryURL: "https://registry.example.com",
                                         signing: CISigningOptions(verificationEnabled: true))
        #expect(throws: CISnippetError.self) { try CISnippetGenerator.generate(request) }
    }

    @Test(arguments: [CIAuthMode.registryToken, .netrcData])
    func gitHubActions(_ auth: CIAuthMode) throws {
        let signing = try CISigningOptions(certificatePath: "./certs/signing.der", keyPath: "/run/signing-key.der",
                                           verificationEnabled: true)
        let request = try input(auth, scope: "Acme", tenant: "My-Org", signing: signing)
        let result = try #require(try CISnippetGenerator.generate(request).first)
        #expect([result] == (try CISnippetGenerator.generate(request)))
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
            #expect(body.contains("| swiftregistry login --registry \"$REGISTRY_URL\" --token-stdin --netrc \"$registry_credentials/netrc\" --swiftpm-config \"$registry_credentials/registries.json\" > /dev/null"))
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
        let result = try #require(try CISnippetGenerator.generate(input(.netrcData)).first)
        #expect(result.body.contains("swift package-registry set \"$REGISTRY_URL\""))
        #expect(!result.body.contains("--scope"))
        #expect(!result.body.contains("SIGNING_KEY_PATH"))
        // 스니펫은 SwiftPM 의 기본값(서명 검증 켬)을 낮추지 않는다.
        #expect(!result.body.contains("--disable-signature-validation"))
        #expect(result.body.contains("          swift package --config-path \"$registry_credentials\" --netrc-file \"$registry_credentials/netrc\" --netrc resolve\n"))
        // 시크릿을 쓰는 워크플로다: 수동 실행을 두지 않고, 배포 브랜치를 제한할 수 있는 환경을 쓴다.
        #expect(result.body.contains("on:\n  push:\n    branches: [main]\npermissions:"))
        #expect(!result.body.contains("workflow_dispatch"))
        #expect(result.body.contains("    runs-on: ubuntu-latest\n    environment: swift-registry\n"))
        #expect(result.caveats.contains { $0.code == "common.manifestCode" && $0.message.contains("자격 증명을 읽을 수 있습니다") })
    }

    @Test
    func packagePath() throws {
        let request = try CISnippetInput(platform: .gitHubActions, authMode: .registryToken,
                                         registryURL: "https://registry.example.com", packagePath: "server")
        let body = try #require(try CISnippetGenerator.generate(request).first).body
        #expect(body.contains("    defaults:\n      run:\n        working-directory: 'server'\n    env:\n"))
        for path in ["/etc", "../outside", "a/../../b", "-x", "a b", "a'b", "$(id)", ""] {
            #expect(throws: CISnippetError.self) {
                try CISnippetInput(platform: .gitHubActions, authMode: .registryToken,
                                   registryURL: "https://registry.example.com", packagePath: path)
            }
        }
    }

    /// 주의 사항의 코드는 화면의 번역 키다 — 한 스니펫 안에서 겹치지 않고, 모든 플랫폼이 낼 수 있는 코드는
    /// `web/messages/*.json` 의 `integrationSnippets.caveats` 에 있어야 한다(그쪽 테스트가 대조한다).
    @Test(arguments: CIPlatform.allCases, [CIAuthMode.registryToken, .netrcData])
    func caveatCodesAreUniquePerSnippet(_ platform: CIPlatform, _ auth: CIAuthMode) throws {
        let request = try CISnippetInput(platform: platform, authMode: auth, registryURL: "https://registry.example.com",
                                         tenant: "acme", signing: CISigningOptions(certificatePath: "a.der", keyPath: "a.key"))
        for snippet in try CISnippetGenerator.generate(request) {
            let codes = snippet.caveats.map(\.code)
            #expect(Set(codes).count == codes.count)
            #expect(codes.allSatisfy { $0.range(of: #"^[a-z]+\.[A-Za-z]+$"#, options: .regularExpression) != nil })
        }
    }

    /// 화면은 코드로 자기 로케일의 문구를 고른다. 생성기가 내는 코드마다 번역이 있고, 번역문의 `{이름}` 자리는
    /// 생성기가 주는 인자와 맞아야 한다(없으면 그 로케일에 한국어 원문이나 채워지지 않은 자리가 보인다).
    @Test(arguments: ["ko", "en", "ja"])
    func everyCaveatHasATranslation(_ locale: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("web/messages/\(locale).json"))
        let messages = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let section = try #require(messages["integrationSnippets"] as? [String: Any])
        let translations = try #require(section["caveatMessages"] as? [String: String])
        var emitted: Set<String> = []
        for platform in CIPlatform.allCases {
            for auth in [CIAuthMode.registryToken, .netrcData] {
                for signing in try [CISigningOptions(), CISigningOptions(certificatePath: "a.der", keyPath: "a.key"),
                                    CISigningOptions(verificationEnabled: platform != .xcodeCloud)] {
                    let request = try CISnippetInput(platform: platform, authMode: auth,
                                                     registryURL: "https://registry.example.com", tenant: "acme",
                                                     signing: signing)
                    for caveat in try CISnippetGenerator.generate(request).flatMap(\.caveats) {
                        emitted.insert(caveat.code)
                        let template = try #require(translations[caveat.code], "\(locale): \(caveat.code)")
                        let placeholders = Set(template.matches(of: /\{(\w+)\}/).map { String($0.1) })
                        #expect(placeholders == Set(caveat.parameters.keys), "\(locale): \(caveat.code)")
                        // ko 문구는 서버 원문의 사본이다 — 한쪽만 고치면 여기서 드러난다.
                        if locale == "ko" {
                            let filled = caveat.parameters.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
                            #expect(filled == caveat.message)
                        }
                    }
                }
            }
        }
        // 번역만 있고 생성기가 내지 않는 코드는 지워진 주의 사항의 잔재다.
        #expect(Set(translations.keys) == emitted)
        // 입력 오류의 식별자도 같다 — 화면이 422 를 이 문구로 보여 준다.
        let invalid = try #require(section["invalid"] as? [String: String])
        #expect(Set(invalid.keys) == Set(CISnippetError.Field.allCases.map(\.rawValue)))
    }

    /// 서명 주체 검사를 켠 생성물만 «기준 기록이 있어야 변화를 잡는다»고 알린다(끈 생성물은 켜라고 알린다).
    @Test
    func signingEntityCaveatFollowsTheOption() throws {
        func codes(_ enabled: Bool) throws -> [String] {
            try CISnippetGenerator.generate(CISnippetInput(
                platform: .jenkins, authMode: .registryToken, registryURL: "https://registry.example.com",
                signing: CISigningOptions(verificationEnabled: enabled)))[0].caveats.map(\.code)
        }
        #expect(try codes(true).contains("signing.entityBaseline") && !codes(true).contains("signing.defaultOnly"))
        #expect(try codes(false).contains("signing.defaultOnly") && !codes(false).contains("signing.entityBaseline"))
    }
}
