/// API·CLI·UI가 공유하는 순수 텍스트 생성기. 파일 쓰기나 비밀 조회는 호출자 책임이다.
public enum CISnippetGenerator {
    public static let registryTokenSecret = "SWIFTPM_REGISTRY_TOKEN"
    public static let netrcDataSecret = "SWIFTPM_NETRC_DATA"
    /// 시크릿을 둘 GitHub 환경의 이름. 저장소 시크릿은 쓰기 권한자가 아무 브랜치의 워크플로로 읽을 수 있으므로,
    /// 배포 브랜치를 제한할 수 있는 환경 시크릿을 쓰게 한다.
    public static let environmentName = "swift-registry"

    /// 플랫폼의 설정 파일들. 지금은 모든 플랫폼이 하나를 내지만, 호출자는 목록으로 받는다.
    public static func generate(_ input: CISnippetInput) throws -> [CISnippet] {
        switch input.platform {
        case .gitHubActions: return [gitHubActions(input, selfHosted: false)]
        case .ghes: return [gitHubActions(input, selfHosted: true)]
        case .jenkins: return [jenkins(input)]
        case .gitLabCI: return [gitLabCI(input)]
        case .bitrise: return [bitrise(input)]
        case .fastlane: return [fastlane(input)]
        case .xcodeCloud:
            // Xcode Cloud 는 의존성을 스스로 해석하고 그 명령에 옵션을 줄 수 없다. 서명 주체 검사를 강제하지 못하는데
            // 켜 달라는 입력을 조용히 받아들이면, 호출자가 거부하려던 서명자 변경이 그대로 통과한다.
            guard !input.signing.verificationEnabled else {
                throw CISnippetError.invalidInput(.xcodeSigningEntity, "Xcode Cloud 에서는 서명 주체 검사를 강제할 수 없습니다(서명 검증 옵션을 끄세요)")
            }
            return [xcodeCloud(input)]
        }
    }

    /// 검증을 끄는 옵션은 내지 않는다 — SwiftPM 의 기본값(서명 검증 켬)을 스니펫이 낮추면 안 된다.
    /// 켜 달라는 입력이면 기본값에 더해 서명 주체가 바뀐 것까지 오류로 본다. `--netrc` 는 macOS 러너의 Keychain 에
    /// 같은 레지스트리의 옛 자격 증명이 있어도 방금 쓴 netrc 를 쓰게 한다.
    static func resolveCommand(_ input: CISnippetInput) -> String {
        input.signing.verificationEnabled
            ? "swift package --config-path \"$registry_credentials\" --netrc-file \"$registry_credentials/netrc\" --netrc --enable-signature-validation --resolver-signing-entity-checking strict resolve"
            : "swift package --config-path \"$registry_credentials\" --netrc-file \"$registry_credentials/netrc\" --netrc resolve"
    }

    /// 모든 플랫폼에 공통인 주의 사항 뒤에 입력에 따른 것을 붙인다.
    static func caveats(_ input: CISnippetInput, platform: [CISnippetCaveat], removesCredentials: Bool = true,
                        canEnforceSigningEntity: Bool = true) -> [CISnippetCaveat] {
        var caveats: [CISnippetCaveat] = [.init("common.toolchain", "Swift 도구 체인과 swiftregistry CLI를 러너에 준비하세요(netrc 방식은 jq도 씁니다).")] + platform + [
            removesCredentials
                ? .init("common.netrcRemoved", "레지스트리 자격은 작업별 임시 디렉터리에 저장하고 작업 종료 시 삭제합니다.")
                : .init("common.netrcKept", "빌드를 위해 ~/.netrc를 새로 만듭니다. 같은 이름의 파일이 있으면 인증 단계를 중단합니다."),
            .init("common.checkScope", "공개 호스트 검사는 해석된 의존성을 진단합니다. resolve 중의 네트워크 접근을 차단하지 않습니다."),
            .init("common.manifestCode", "의존성 해석은 패키지 매니페스트의 코드를 실행하며, 그 코드는 러너에 놓인 레지스트리 자격 증명을 읽을 수 있습니다. 읽기 전용의 최소 권한 토큰을 쓰세요."),
        ]
        if input.authMode == .netrcData {
            caveats.append(.init("auth.netrcFormat", "netrc 방식은 토큰 인증을 선언합니다. SWIFTPM_NETRC_DATA 의 내용은 `machine <호스트> login token password <토큰>` 형식이어야 합니다."))
        }
        if input.tenant != nil {
            caveats.append(.init("input.tenant", "조직 slug는 메타데이터입니다. registry URL에는 해당 테넌트의 실제 엔드포인트를 지정하세요."))
        }
        if input.signing.certificatePath != nil {
            caveats.append(.init("signing.files", "인증서와 키는 러너에 안전하게 준비하세요. 이 경로는 publish용이며 다운로드 검증의 trust root 설정은 별도로 필요합니다."))
        }
        if !canEnforceSigningEntity {
            caveats.append(.init("signing.cannotEnforce", "서명 검증은 SwiftPM 기본 동작을 따릅니다. 이 플랫폼은 의존성을 받는 명령을 스스로 실행하므로 서명 주체 변경을 오류로 만드는 옵션을 줄 수 없습니다."))
        } else if !input.signing.verificationEnabled {
            caveats.append(.init("signing.defaultOnly", "서명 검증은 SwiftPM 기본 동작을 따릅니다. 서명 주체 변경까지 오류로 보려면 서명 검증 옵션을 켜세요."))
        } else {
            caveats.append(.init("signing.entityBaseline", "서명 주체 검사는 이전에 기록된 서명자와 비교합니다(~/.swiftpm/security/signing-entities/). 매번 새로 만들어지는 러너에는 그 기록이 없어, 작업과 작업 사이에 서명자가 바뀐 것은 잡지 못합니다. 그것까지 잡으려면 신뢰하는 기준의 그 디렉터리를 작업 시작 때 복원하세요."))
        }
        return caveats
    }

    private static func gitHubActions(_ input: CISnippetInput, selfHosted: Bool) -> CISnippet {
        let setRegistry = input.scope == nil
            ? "swift package-registry set \"$REGISTRY_URL\""
            : "swift package-registry set --scope \"$REGISTRY_SCOPE\" \"$REGISTRY_URL\""
        let resolve = resolveCommand(input)
        var environment = ["      REGISTRY_URL: '\(input.registryURL)'"]
        // 패키지가 저장소 루트에 없으면 모든 단계를 그 디렉터리에서 돌린다(검증된 상대 경로만 들어온다).
        let workingDirectory = input.packagePath.map {
            "    defaults:\n      run:\n        working-directory: '\($0)'\n"
        } ?? ""
        if let scope = input.scope {
            environment.append("      REGISTRY_SCOPE: '\(scope.value)'")
        }
        if let tenant = input.tenant {
            environment.append("      REGISTRY_TENANT: '\(tenant)'")
        }
        if let certificate = input.signing.certificatePath, let key = input.signing.keyPath {
            environment.append("      SIGNING_CERTIFICATE_PATH: '\(certificate)'")
            environment.append("      SIGNING_KEY_PATH: '\(key)'")
        }
        // 인증과 서명 파일 확인의 명령은 다른 플랫폼의 스크립트와 같은 줄을 쓴다(한쪽만 고쳐 어긋나지 않게).
        var authenticationEnvironment = ["\(secretName(input)): ${{ secrets.\(secretName(input)) }}"]
        var authenticationRun = ["set +x", "test -n \"$\(secretName(input))\"", "umask 077"]
        if input.authMode == .netrcData {
            authenticationEnvironment.append("REGISTRY_AUTH_HOST: '\(SwiftPMRegistryAuth.authKey(fromRegistry: input.registryURL))'")
            authenticationRun.append("trap 'rm -f \"${netrc_file:-}\"' EXIT")
        }
        authenticationRun += authenticationLines(input)
        let authentication = ([
            "      - name: Authenticate registry",
            "        shell: bash",
            "        env:",
        ] + authenticationEnvironment.map { "          " + $0 } + ["        run: |"]
            + authenticationRun.map { "          " + $0 }).joined(separator: "\n")
        let signingLines = signingCheckLines(input)
        let signingFiles = signingLines.isEmpty ? "" : ([
            "      - name: Check signing files",
            "        shell: bash",
            "        run: |",
        ] + signingLines.map { "          " + $0 }).joined(separator: "\n") + "\n"
        let body = """
        name: Swift registry
        on:
          push:
            branches: [main]
        permissions:
          contents: read
        jobs:
          registry:
            runs-on: \(selfHosted ? "[self-hosted, \(runnerLabel)]" : "ubuntu-latest")
            environment: \(environmentName)
        \(workingDirectory)    env:
        \(environment.joined(separator: "\n"))
            steps:
              - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7
                with:
                  persist-credentials: false
              - name: Prepare registry credentials
                id: credentials
                shell: bash
                run: |
                  registry_credentials=$(mktemp -d "$RUNNER_TEMP/swiftregistry.XXXXXXXX")
                  echo "directory=$registry_credentials" >> "$GITHUB_OUTPUT"
                  echo "registry_credentials=$registry_credentials" >> "$GITHUB_ENV"
              - name: Configure registry
                shell: bash
                run: |
                  \(setRegistry)
        \(authentication)
        \(signingFiles)      - name: Resolve with signing verification options
                shell: bash
                run: |
                  \(resolve)
              - name: Check registry configuration
                shell: bash
                run: swiftregistry doctor
              - name: Check public host leakage
                shell: bash
                run: swiftregistry mirror check --deny-public-host
              - name: Remove registry credentials
                if: always() && steps.credentials.outputs.directory != ''
                env:
                  owned_directory: ${{ steps.credentials.outputs.directory }}
                shell: bash
                run: rm -rf -- "$owned_directory"
        """ + "\n"
        var platform: [CISnippetCaveat] = [
            .init("github.environmentSecrets", "인증 정보는 저장소 시크릿이 아니라 `swift-registry` 환경의 시크릿으로 등록하고, 그 환경의 배포 브랜치를 main 으로 제한하세요. 저장소 시크릿은 쓰기 권한이 있는 누구나 다른 브랜치의 워크플로로 읽을 수 있습니다."),
            .init("github.trigger", "신뢰하지 않는 브랜치·풀 리퀘스트에서 이 워크플로가 돌지 않게 하세요(기본 트리거는 main 푸시뿐입니다)."),
        ]
        if selfHosted {
            platform.append(.init("ghes.actions", "GitHub Enterprise Server 에서는 고정한 actions/checkout 커밋을 쓸 수 있어야 합니다(GitHub Connect 나 조직에 동기화한 액션). `\(runnerLabel)` 라벨을 Swift 도구 체인이 있는 Unix·macOS 러너에 붙이세요."))
        }
        let caveats = caveats(input, platform: platform)
        return CISnippet(fileName: ".github/workflows/swift-registry.yml", format: .yaml, body: body, caveats: caveats)
    }
}
