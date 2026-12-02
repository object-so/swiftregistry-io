/// GitHub Actions 밖의 플랫폼. 모두 같은 셸 스크립트(``CISnippetGenerator/script(_:_:)``)를 플랫폼의 문법으로 감싼다 —
/// 시크릿은 플랫폼의 저장소가 환경 변수로 넣어 주고, 사용자 값은 검증을 거쳐 변수로만 들어간다.
extension CISnippetGenerator {
    /// 플랫폼마다 다른 스크립트의 실행 조건.
    struct ScriptOptions {
        /// 스크립트가 저장소 루트가 아닌 곳에서 시작하는 플랫폼에서 먼저 옮겨 갈 위치(셸 표현식).
        var startDirectory: String?
        /// 레지스트리 설정을 사용자 수준에 쓴다(패키지 디렉터리가 아니라 Xcode 가 읽는 자리).
        var globalConfiguration = false
        /// 의존성 해석을 스크립트가 직접 한다. 플랫폼이 뒤에서 해석하면 끈다.
        var resolves = true
        /// 끝날 때 자격 증명을 지운다. 플랫폼이 뒤에서 자격 증명을 써야 하면 끈다.
        var removesCredentials = true
        /// netrc 시크릿이 Base64 한 줄로 들어온다(공백이 든 값을 가릴 수 없는 플랫폼).
        var netrcIsBase64 = false
        /// 패키지 디렉터리 대신 옮겨 갈 디렉터리의 변수 이름(Xcode 프로젝트 옆에서 도는 플랫폼).
        var directoryVariable: String?
        /// 패키지 디렉터리로 옮겨 가지 않는다(패키지 경로를 쓰지 않는 플랫폼 — `PACKAGE_PATH` 도 선언되지 않는다).
        var ignoresPackagePath = false
    }

    /// 본문에 넣을 변수(이름, 값). 값은 입력 검증의 허용 목록을 통과한 문자만 가지므로 작은따옴표로 감싸면 된다.
    static func variables(_ input: CISnippetInput) -> [(name: String, value: String)] {
        var result = [(name: "REGISTRY_URL", value: input.registryURL)]
        if let scope = input.scope { result.append(("REGISTRY_SCOPE", scope.value)) }
        if let tenant = input.tenant { result.append(("REGISTRY_TENANT", tenant)) }
        if input.authMode == .netrcData {
            result.append(("REGISTRY_AUTH_HOST", SwiftPMRegistryAuth.authKey(fromRegistry: input.registryURL)))
        }
        if let packagePath = input.packagePath { result.append(("PACKAGE_PATH", packagePath)) }
        if let certificate = input.signing.certificatePath, let key = input.signing.keyPath {
            result.append(("SIGNING_CERTIFICATE_PATH", certificate))
            result.append(("SIGNING_KEY_PATH", key))
        }
        return result
    }

    static func secretName(_ input: CISnippetInput) -> String {
        input.authMode == .registryToken ? registryTokenSecret : netrcDataSecret
    }

    /// POSIX sh 스크립트의 줄들. 사용자 값과 시크릿은 변수 참조로만 나타난다.
    static func script(_ input: CISnippetInput, _ options: ScriptOptions = ScriptOptions()) -> [String] {
        var lines = ["set -eu", "set +x"]
        if let start = options.startDirectory { lines.append("cd \(start)") }
        if let variable = options.directoryVariable {
            lines.append("cd \"$\(variable)\"")
        } else if input.packagePath != nil, !options.ignoresPackagePath {
            lines.append("cd \"$PACKAGE_PATH\"")
        }
        if options.removesCredentials {
            lines.append("registry_credentials=$(mktemp -d)")
        } else {
            // Xcode reads the default netrc after post-clone. A hard link publishes it without replacing an existing file.
            lines.append("test ! -e \"$HOME/.netrc\" && test ! -L \"$HOME/.netrc\" || { echo 'Existing .netrc; cannot configure Xcode Cloud' >&2; exit 1; }")
            lines.append("registry_credentials=$(mktemp -d \"$HOME/.swiftregistry.XXXXXXXX\")")
        }
        lines.append("trap 'rm -rf -- \"$registry_credentials\"' EXIT")

        let scope = input.scope == nil ? "" : "--scope \"$REGISTRY_SCOPE\" "
        let global = options.globalConfiguration ? "--global " : ""
        lines.append("swift package-registry set \(global)\(scope)\"$REGISTRY_URL\"")

        lines.append("test -n \"$\(secretName(input))\"")
        lines.append("umask 077")
        lines += authenticationLines(input, netrcIsBase64: options.netrcIsBase64)
        if !options.removesCredentials {
            lines += ["test ! -d \"$HOME/.netrc\"", "ln \"$registry_credentials/netrc\" \"$HOME/.netrc\""]
        }
        lines += signingCheckLines(input)
        if options.resolves { lines.append(resolveCommand(input)) }
        lines += ["swiftregistry doctor", "swiftregistry mirror check --deny-public-host"]
        return lines
    }

    /// 직접 운영하는 러너·에이전트를 고르는 라벨. 스크립트가 POSIX sh 와 Swift 도구 체인을 쓰므로, 라벨 없이
    /// «아무 러너»를 고르면 Windows 나 도구가 없는 호스트에 배정될 수 있다. 맞는 호스트에만 이 라벨을 붙인다.
    public static let runnerLabel = "swift-registry"

    /// 자격 증명을 러너에 놓는 명령들. GitHub Actions 본문과 다른 플랫폼의 스크립트가 같은 줄을 쓴다.
    static func authenticationLines(_ input: CISnippetInput, netrcIsBase64: Bool = false) -> [String] {
        let usesDefaultFiles = input.platform == .xcodeCloud
        let netrc = "$registry_credentials/netrc"
        let config = usesDefaultFiles ? "$HOME/.swiftpm/configuration/registries.json" : "$registry_credentials/registries.json"
        let loginPaths = " --netrc \"\(netrc)\" --swiftpm-config \"\(config)\""
        let inheritedConfiguration = usesDefaultFiles ? [] : [
            "shared_config=\"$HOME/.swiftpm/configuration\"",
            "if [ -n \"${XDG_CONFIG_HOME:-}\" ]; then shared_config=\"$XDG_CONFIG_HOME/swiftpm/configuration\"; fi",
            "if [ \"$(uname -s)\" = Darwin ] && [ -d \"$HOME/Library/org.swift.swiftpm/configuration\" ]; then shared_config=\"$HOME/Library/org.swift.swiftpm/configuration\"; fi",
            "for file in registries.json mirrors.json; do",
            "  if [ -e \"$shared_config/$file\" ] || [ -L \"$shared_config/$file\" ]; then",
            "    cp \"$shared_config/$file\" \"$registry_credentials/$file\"",
            "  fi",
            "done",
        ]
        switch input.authMode {
        case .registryToken:
            return inheritedConfiguration + [
                "printf '%s' \"$SWIFTPM_REGISTRY_TOKEN\" | swiftregistry login --registry \"$REGISTRY_URL\" --token-stdin\(loginPaths) > /dev/null",
            ]
        case .netrcData:
            return inheritedConfiguration + [
                "netrc_file=\"$registry_credentials/netrc.tmp\"",
                netrcIsBase64
                    ? "printf '%s' \"$SWIFTPM_NETRC_DATA\" | base64 -d > \"$netrc_file\""
                    : "printf '%s\\n' \"$SWIFTPM_NETRC_DATA\" > \"$netrc_file\"",
                "chmod 600 \"$netrc_file\"",
                "mv -f \"$netrc_file\" \"\(netrc)\"",
                "config=\"\(config)\"",
                "mkdir -p \"$(dirname \"$config\")\"",
                "test -f \"$config\" || printf '%s\\n' '{\"authentication\":{},\"registries\":{},\"version\":1}' > \"$config\"",
                "jq --arg host \"$REGISTRY_AUTH_HOST\" '.authentication[$host] = {\"type\": \"token\"}' \"$config\" > \"$config.tmp\"",
                "mv -f \"$config.tmp\" \"$config\"",
            ]
        }
    }

    /// 게시용 서명 파일이 일반 파일이고 읽을 수 있는지 확인한다. 한 줄에 하나씩 쓴다 — `a && b` 에서 a 의 실패는
    /// `set -e` 가 보지 않아 스크립트가 계속 간다.
    static func signingCheckLines(_ input: CISnippetInput) -> [String] {
        guard input.signing.certificatePath != nil else { return [] }
        return [
            "test -f \"$SIGNING_CERTIFICATE_PATH\"",
            "test -r \"$SIGNING_CERTIFICATE_PATH\"",
            "test -f \"$SIGNING_KEY_PATH\"",
            "test -r \"$SIGNING_KEY_PATH\"",
        ]
    }

    static func indented(_ lines: [String], _ width: Int) -> String {
        let pad = String(repeating: " ", count: width)
        return lines.map { pad + $0 }.joined(separator: "\n")
    }

    static func jenkins(_ input: CISnippetInput) -> CISnippet {
        let environment = variables(input).map { "\($0.name) = '\($0.value)'" }
        // Groovy 의 ''' 문자열은 `$` 를 보간하지 않지만 역슬래시는 해석하므로 두 번 쓴다.
        let body = script(input).map { $0.replacingOccurrences(of: "\\", with: "\\\\") }
        let secret = secretName(input)
        let text = """
        pipeline {
            agent { label '\(runnerLabel)' }
            options { disableConcurrentBuilds() }
            environment {
        \(indented(environment, 8))
            }
            stages {
                stage('Swift registry') {
                    when { branch 'main' }
                    steps {
                        withCredentials([string(credentialsId: '\(secret)', variable: '\(secret)')]) {
                            sh '''#!/bin/sh
        \(indented(body, 20))
                            '''
                        }
                    }
                }
            }
        }
        """ + "\n"
        return CISnippet(fileName: "Jenkinsfile", format: .groovy, body: text, caveats: caveats(input, platform: [
            .init("jenkins.credentials", "시크릿은 Jenkins Credentials 의 Secret text 로 등록하세요(ID 는 \(secret)). 폴더·파이프라인 범위로 좁히세요.", ["secret": secret]),
            .init("jenkins.label", "`\(runnerLabel)` 라벨을 Swift 도구 체인이 있는 Unix·macOS 에이전트에 붙이세요(스크립트는 POSIX sh 입니다). 다른 라벨을 쓰면 `agent` 줄을 바꾸세요."),
            .init("jenkins.multibranch", "`when { branch 'main' }` 은 멀티브랜치 파이프라인에서만 동작합니다. 일반 Pipeline 잡에서는 브랜치 이름이 없어 이 단계가 오류 없이 건너뛰어지고, 검사가 한 번도 돌지 않은 채 빌드가 성공합니다 — 그런 잡에서는 `when` 줄을 지우세요."),
            .init("jenkins.trust", "`when { branch 'main' }` 은 보안 경계가 아닙니다. Jenkins 는 Jenkinsfile 이 실행되는 사람을 범위 안의 자격 증명을 마음대로 쓸 수 있는 사람으로 봅니다 — 브랜치의 Jenkinsfile 을 고치면 이 조건을 지우고 같은 자격 증명을 꺼낼 수 있습니다. 멀티브랜치·조직 폴더에서는 Branch Source 의 신뢰 정책으로 신뢰하지 않는 풀 리퀘스트·브랜치의 Jenkinsfile 이 실행되지 않게 하거나, 이 단계를 컨트롤러에 정의한 main 전용 파이프라인에 두세요."),
        ]))
    }

    static func gitLabCI(_ input: CISnippetInput) -> CISnippet {
        let environment = variables(input).map { "\($0.name): '\($0.value)'" }
        let text = """
        swift-registry:
          rules:
            - if: '$CI_COMMIT_BRANCH == $CI_DEFAULT_BRANCH && $CI_COMMIT_REF_PROTECTED == "true"'
          tags: [\(runnerLabel)]
          variables:
        \(indented(environment, 4))
          script:
            - |
        \(indented(script(input, ScriptOptions(netrcIsBase64: true)), 6))
        """ + "\n"
        let secret = secretName(input)
        var platform: [CISnippetCaveat] = [
            .init("gitlab.variables", "\(secret) 는 CI/CD 변수로 등록하고 Protected 와 Masked 를 켜세요. Protected 변수는 보호된 브랜치의 파이프라인에만 전달됩니다.", ["secret": secret]),
        ]
        if input.authMode == .netrcData {
            // GitLab 은 공백이 든 값을 가릴 수 없다. netrc 는 공백을 가지므로 Base64 한 줄로 받는다.
            platform.append(.init("gitlab.encodedNetrc", "GitLab 은 공백이 있는 값을 Masked 로 저장할 수 없습니다. netrc 내용을 Base64 한 줄로 인코딩해 등록하세요(`base64 < netrc | tr -d '\\n'` — GNU 와 macOS 에서 같이 동작합니다). 스크립트가 디코드합니다."))
            platform.append(.init("gitlab.masking", "GitLab 이 가리는 것은 등록한 Base64 문자열뿐입니다. 디코드된 토큰은 로그에서 가려지지 않으므로 스크립트에 토큰을 출력하는 명령을 더하지 마세요. 가능하면 토큰 방식을 쓰세요(토큰 값 자체를 Masked 로 등록할 수 있습니다)."))
        }
        return CISnippet(fileName: ".gitlab-ci.yml", format: .yaml, body: text, caveats: caveats(input, platform: platform + [
            .init("gitlab.tags", "`\(runnerLabel)` 태그를 Swift 도구 체인이 있는 Unix·macOS 러너에 붙이세요. 공유 러너의 이미지로 돌리려면 `tags:` 를 지우고 `image:` 를 지정하세요."),
        ]))
    }

    static func bitrise(_ input: CISnippetInput) -> CISnippet {
        let environment = variables(input).map { "- \($0.name): '\($0.value)'" }
        let text = """
        format_version: "13"
        default_step_lib_source: https://github.com/bitrise-io/bitrise-steplib.git
        app:
          envs:
        \(indented(environment, 4))
        workflows:
          swift-registry:
            steps:
              - git-clone@8.5.1: {}
              - script@1.2.1:
                  title: Swift registry
                  inputs:
                    - content: |
                        #!/bin/sh
        \(indented(script(input), 16))
        """ + "\n"
        let secret = secretName(input)
        return CISnippet(fileName: "bitrise.yml", format: .yaml, body: text, caveats: caveats(input, platform: [
            .init("bitrise.secrets", "\(secret) 는 Bitrise 의 Secrets 에 등록하고 «Expose for Pull Requests» 를 끄세요.", ["secret": secret]),
            .init("bitrise.trigger", "이 워크플로를 신뢰하는 브랜치의 트리거에만 연결하세요(트리거 맵은 생성하지 않습니다)."),
            .init("bitrise.pinned", "스텝은 정확한 버전으로 고정했습니다(git-clone 8.5.1, script 1.2.1 — 2026-10-12 의 스텝 라이브러리 기준). 올릴 때는 변경 내용을 확인하세요."),
        ]))
    }

    static func fastlane(_ input: CISnippetInput) -> CISnippet {
        let environment = variables(input).map { "ENV[\"\($0.name)\"] = '\($0.value)'" }
        // fastlane 의 sh 는 fastlane 디렉터리에서 돈다. 작은따옴표 heredoc 은 보간도 이스케이프도 하지 않는다.
        let body = script(input, ScriptOptions(startDirectory: ".."))
        let text = """
        lane :swift_registry do
        \(indented(environment, 2))
          sh(<<~'SCRIPT', log: false)
        \(indented(body, 4))
          SCRIPT
        end
        """ + "\n"
        let secret = secretName(input)
        return CISnippet(fileName: "fastlane/Fastfile", format: .ruby, body: text, caveats: caveats(input, platform: [
            .init("fastlane.secrets", "\(secret) 는 이 lane 을 부르는 CI 의 시크릿 저장소에서 환경 변수로 넣으세요. Fastfile 이나 `.env` 파일에 적지 마세요.", ["secret": secret]),
            .init("fastlane.trust", "이 lane 을 신뢰하지 않는 브랜치·풀 리퀘스트의 빌드에서 부르지 마세요."),
        ]))
    }

    /// Xcode Cloud 는 스크립트 하나(`ci_post_clone.sh`)로 낸다. Apple 문서의 두 사실에 맞춘 것이다:
    /// - Xcode Cloud 는 자동 해석을 하지 않고 **커밋된 `Package.resolved`** 로 의존성을 받는다. 그래서 공개 호스트 검사는
    ///   복제 직후에 그 파일을 진단하면 실제로 빌드되는 그래프를 본다.
    /// - 한 스크립트가 만든 파일은 다른 스크립트에서 쓸 수 없고 삭제된다고 적혀 있다. 비공개 레지스트리의 자격 증명을
    ///   넣는 공식 수단은 문서에 없다. 인증 단계는 문서화되지 않은 동작에 기대므로 그 사실을 첫 주의 사항으로 알린다.
    static func xcodeCloud(_ input: CISnippetInput) -> CISnippet {
        // `ci_scripts` 는 Xcode 프로젝트·워크스페이스 옆에 있어야 Xcode Cloud 가 찾는다. 검사도 그 디렉터리에서 한다
        // (커밋된 Package.resolved 가 프로젝트 안에 있다). 패키지의 위치는 여기서 쓰지 않는다 — 프로젝트 디렉터리를
        // 주지 않으면 저장소 루트다(패키지 경로로 대신하면 루트의 프로젝트 옆이 아닌 곳에 스크립트가 놓인다).
        let project = input.xcodeProjectPath
        let values = variables(input).filter { $0.name != "PACKAGE_PATH" } + (project.map { [("XCODE_PROJECT_PATH", $0)] } ?? [])
        let assignments = values.flatMap { ["\($0.name)='\($0.value)'", "export \($0.name)"] }
        // 설정은 사용자 수준에 쓰고, 해석은 하지 않으며, 자격 증명을 지우지 않는다(빌드 환경은 빌드마다 새로 만들어진다).
        var options = ScriptOptions(startDirectory: "\"$CI_PRIMARY_REPOSITORY_PATH\"", globalConfiguration: true,
                                    resolves: false, removesCredentials: false)
        options.directoryVariable = project == nil ? nil : "XCODE_PROJECT_PATH"
        options.ignoresPackagePath = true
        let body = script(input, options)
        let directory = (project.map { $0 + "/" } ?? "") + "ci_scripts/"
        let secret = secretName(input)
        let notes = caveats(input, platform: [
            .init("xcodecloud.authNotGuaranteed", "Xcode Cloud 에서 비공개 레지스트리의 인증은 보장되지 않습니다. Apple 은 그 수단을 문서화하지 않았고, 스크립트가 만든 파일(~/.netrc 포함)이 뒤 단계까지 남는다고 약속하지 않습니다. 이 스크립트의 인증 단계는 문서화되지 않은 동작에 기대므로, 실제 워크플로에서 의존성 해석이 되는지 먼저 확인하세요."),
            .init("xcodecloud.secrets", "\(secret) 는 Xcode Cloud 워크플로의 환경 변수로 등록하고 Secret 으로 표시하세요.", ["secret": secret]),
            .init("xcodecloud.executable", "스크립트에 실행 권한을 주세요(`chmod +x`). `ci_scripts` 디렉터리는 Xcode 프로젝트나 워크스페이스와 같은 위치에 있어야 합니다."),
            .init("xcodecloud.cli", "swiftregistry CLI 는 Xcode Cloud 에 없으므로 이 스크립트 안에서 먼저 설치하거나 `ci_scripts` 에 포함하세요. 스크립트는 swiftregistry 를 이름으로 부르므로, `ci_scripts` 에 넣었다면 그 디렉터리를 PATH 에 더하는 줄을 스크립트 앞에 넣으세요."),
            .init("xcodecloud.resolved", "Xcode Cloud 는 커밋된 Package.resolved 로 의존성을 받습니다. 공개 호스트 검사는 그 파일을 진단하므로 반드시 커밋하세요."),
            .init("xcodecloud.trigger", "풀 리퀘스트 빌드에서 시크릿을 쓰지 않게 워크플로의 시작 조건을 신뢰하는 브랜치로 제한하세요."),
        ], removesCredentials: false, canEnforceSigningEntity: false)
        return CISnippet(fileName: directory + "ci_post_clone.sh", format: .sh,
                         body: (["#!/bin/sh"] + assignments + body).joined(separator: "\n") + "\n", caveats: notes)
    }
}
