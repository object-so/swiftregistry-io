---
name: swiftregistry-ci-diagnostics
description: CI 에서 Swift Registry 를 쓰도록 설정 파일을 만들고, 레지스트리와 관련된 CI 빌드 실패를 진단합니다. swiftregistry ci generate 로 플랫폼별 스니펫을 만들고, doctor·analyze·resolve-test 로 원인을 가립니다.
---

# swiftregistry-ci-diagnostics

CI(GitHub Actions, GHES, Jenkins, GitLab CI, Bitrise, fastlane, Xcode Cloud)가 레지스트리에서 의존성을 받도록 설정하고, 그 과정의 실패를 진단하는 스킬입니다.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- CI 에 레지스트리 설정·인증을 처음 넣을 때.
- 로컬에서는 되는데 CI 에서 의존성 해석이 실패할 때.

다음 경우에는 다른 스킬을 씁니다.

- 개발자 컴퓨터의 설정: `swiftregistry-xcode-setup`.
- 공개 호스트 차단 게이트만 필요: `swiftregistry-no-github-required`.

## Inputs needed (필요 입력)

- CI 플랫폼, 레지스트리 주소, 스코프.
- 인증 방식: `token`(CI 변수 `SWIFTPM_REGISTRY_TOKEN`) 또는 `netrc`(CI 변수 `SWIFTPM_NETRC_DATA`).
- 실패를 진단할 때는 CI 로그의 해당 부분(시크릿이 가려진 것).

## Step-by-step workflow (절차)

1. **스니펫을 만듭니다.** `--output` 을 생략하면 표준 출력으로 냅니다 — 먼저 이렇게 내용을 확인합니다.
   ```bash
   swiftregistry ci generate --platform gitHubActions --registry-url https://registry.example.com --scope <scope>
   ```
   - `--platform`: `gitHubActions`, `ghes`, `jenkins`, `gitLabCI`, `bitrise`, `fastlane`, `xcodeCloud`.
   - `--auth token|netrc`(기본 `token`).
   - `--package-path <상대 경로>`: 패키지가 저장소 루트가 아닐 때(Xcode Cloud 는 쓰지 않습니다).
   - **Xcode Cloud 를 뺀 플랫폼의 스니펫은 `Package.swift` 가 있는 저장소를 전제로 합니다.** 스니펫이 `swift package resolve` 로 해석하기 때문입니다. `Package.swift` 없이 Xcode 프로젝트만 있는 저장소에서는 그 단계가 실패합니다. 이 경우 스니펫에서 **인증 단계와 그 뒤처리(자격 증명을 지우는 단계)를 함께** 가져오고, 아래 내용을 반영해 손으로 합칩니다. 인증 단계는 작업 전용 임시 디렉터리에 자격 증명을 쓰고, 뒤처리 단계는 job 이 실패해도 그 디렉터리만 지웁니다(GitHub Actions 는 `if: always()` 단계, 다른 플랫폼은 `trap`). 인증만 옮기면 계속 켜져 있는 자체 호스팅 러너에 토큰이 남아 다음 job 이 물려받습니다.
     - **Keychain(macOS 러너)**: 스니펫의 원래 해석 명령은 SwiftPM 이 netrc 를 쓰도록 지정하는데, `xcodebuild` 로 바꾸면 그 지정이 사라집니다. 계속 켜져 있는 macOS 러너의 Keychain 에 그 호스트의 예전 자격 증명이 남아 있으면 SwiftPM 이 netrc 보다 그것을 우선해, 새 토큰을 넣고도 401 이 납니다. 러너의 Keychain 에서 그 호스트 항목을 갱신하거나 지우거나, SwiftPM 이 netrc 를 쓰도록 구성해야 합니다(러너를 관리하는 사람이 할 일입니다).
     - **레지스트리 설정**: 스니펫의 설정 단계는 패키지 위치에 설정을 쓰는데, Xcode 는 그 위치를 읽지 않고 워크스페이스·프로젝트 산출물 안의 공유 설정을 읽습니다. 그대로 두면 `xcodebuild` 가 레지스트리 설정을 보지 못합니다. 개발자 컴퓨터에서 `swiftregistry setup xcode --path <산출물> --url … --scope …` 로 만든 산출물 안의 `registries.json` 을 **저장소에 커밋**해 두는 것이 가장 간단합니다(이 파일에는 토큰이 없습니다). 커밋하지 않으려면 CI 에서 같은 명령을 실행합니다.
     - **해석**: `swift package resolve` 대신 `xcodebuild -resolvePackageDependencies`(`-project` 또는 `-workspace` 지정)를 씁니다. 이 단계에도 임시 디렉터리의 `$registry_credentials/netrc` 와 `$registry_credentials/registries.json` 위치를 넘겨야 합니다. 스니펫의 `--netrc-file "$registry_credentials/netrc"` 와 `--config-path "$registry_credentials"` 는 `swift package` 옵션입니다. 생성기는 `xcodebuild` 에 두 위치를 넘기는 방법을 제공하지 않습니다.
     - **`--verify-signatures` 는 이 방식으로 옮겨지지 않습니다.** 그 옵션은 스니펫의 `swift package resolve` 에 서명 검증과 서명 주체의 엄격한 확인을 켜는 옵션을 붙이는 것인데, `xcodebuild` 로 바꾸면 그 옵션이 빠집니다. 손으로 합친 job 은 서명 주체가 바뀌어도 성공합니다. 이 스킬은 `xcodebuild` 에서 같은 정책을 켜는 방법을 알지 못하므로, 사용자가 이 옵션을 원했다면 «Xcode 전용 저장소에서는 이 스니펫으로 서명 주체 확인을 강제하지 못한다»고 그대로 보고합니다.
   - `--xcode-project-path <상대 경로>`: Xcode Cloud 에서 프로젝트·워크스페이스의 디렉터리.
   - `--verify-signatures`: 내려받은 패키지의 서명 주체가 바뀌는 것까지 오류로 봅니다. **`xcodeCloud` 에서는 쓸 수 없습니다** — 함께 주면 명령이 스니펫을 만들지 않고 실패합니다.
   - `--signing-certificate` 와 `--signing-key`: 게시에 사용할 인증서·키 경로(둘을 함께). 생성된 job 은 파일의 존재·읽기 가능 여부만 검사하며, 서명하거나 게시하지 않습니다. 실제 서명·게시가 필요하면 사용하는 Swift 버전의 `swift package-registry publish --help` 를 확인해 별도 단계를 추가하고 검증합니다. 경로 검사 통과를 서명·게시 완료로 보고하지 않습니다.
   - `--json`: 파일 이름·형식·본문·주의 사항을 JSON 으로 냅니다.
   **스니펫에는 공개 호스트 검사가 들어 있습니다.** 만들어지는 job 은 해석한 뒤 `swiftregistry mirror check --deny-public-host` 를 무조건 실행합니다. 이 정책은 `Package.resolved` 에 공개 호스트(github.com 등)의 URL 이 하나라도 있으면 실패하고, 레지스트리 스코프를 설정하거나 미러 매핑을 거는 것으로는 통과하지 못합니다(URL 이 기록에 그대로 남습니다). 그러므로 스니펫을 넣기 전에 둘 중 하나를 정합니다.
   - 의존성을 `.package(id:)` 로 먼저 옮깁니다(`swiftregistry-registry-migration`). 로컬에서 `swiftregistry mirror check --path <프로젝트> --deny-public-host` 가 통과하는지 확인한 뒤 스니펫을 넣습니다.
   - 아직 옮길 수 없으면, 스니펫의 그 검사 줄을 의도한 정책으로 바꾸거나(`--fail-on-registry-miss --mirror-map <파일>`) 뺍니다. 무엇을 바꿨는지 사용자에게 알립니다. 정책의 차이는 `swiftregistry-no-github-required` 를 봅니다. **`--fail-on-registry-miss` 로 바꾸려면 먼저 미러 맵의 모든 항목이 프로젝트의 `mirrors.json` 에 실제로 걸려 있어야 합니다**(그 스킬의 0번). 미러 맵은 검사의 판정만 바꾸고 SwiftPM 이 쓰는 매핑을 설치하지 않습니다. 맵만 주면 CI 의 해석은 공개 호스트에서 그대로 받고 검사는 통과합니다. 매핑이 걸린 `mirrors.json` 이 저장소에 커밋되어 있는지 확인한 뒤에 이 정책을 씁니다.
2. **파일로 씁니다.** 내용을 확인한 뒤 요청 범위 안에서 `--output <저장소 루트>` 를 붙입니다. 새 프로젝트 로컬 파일 생성에 별도 재확인을 요구하지 않습니다(저장소의 워크플로 변경·머지 승인 규칙은 따릅니다). 같은 이름의 파일이 이미 있으면 쓰지 않고 멈춥니다.

   **이미 있는 CI 설정에는 `--force` 를 쓰지 않습니다.** `--force` 는 기존 파일을 읽거나 병합하지 않고 **파일 전체를 바꿉니다**. `.gitlab-ci.yml`, `Jenkinsfile`, `bitrise.yml`, `Fastfile`, 워크플로 파일에 다른 job 이 있으면 전부 사라집니다. 그런 경우에는 1번의 출력에서 필요한 단계만 골라 기존 파일에 손으로 합치고 diff 를 보여 줍니다. `--force` 는 그 파일 전체가 이 명령으로 만든 것임이 확실할 때만, 확인을 받고 씁니다.
3. **자격 파일의 위치를 확인합니다.** 생성된 스크립트는 작업 전용 임시 디렉터리에 레지스트리 자격을 쓰고 작업 종료 시 회수합니다. Xcode Cloud는 후속 빌드에서 읽을 수 있도록 `~/.netrc`를 새로 연결하며, 해당 경로가 이미 사용 중이면 중단합니다. 이전 CLI로 생성한 스니펫에 `rm -f "$HOME/.netrc"`가 남아 있으면 공용 러너에 적용하기 전에 새로 생성합니다.
4. **CI 변수를 등록합니다.** 스니펫은 시크릿을 변수 참조로만 담습니다. 값은 사용자가 CI 의 시크릿 저장소에 직접 넣습니다. 스니펫이 내는 **주의 사항**(예: 서명 기준선)을 사용자에게 전합니다.
5. **실패를 진단합니다.** CI 와 같은 커밋에서 차례로 실행해 어디에서 갈리는지 봅니다.
   ```bash
   swiftregistry doctor --path <프로젝트>        # 설정이 있고 읽히는가
   swiftregistry resolve-test --path <프로젝트>  # 실제 해석
   swiftregistry analyze --path <프로젝트>       # Git URL 과 식별자의 충돌, 매핑되지 않은 스코프
   ```
   **해석을 분석보다 먼저 합니다.** `analyze` 는 `Package.resolved` 를 읽습니다. 그 커밋이 `Package.swift` 를 바꾸고 `Package.resolved` 는 그대로 두었다면, 해석하기 전의 분석은 옛 그래프를 본 것입니다.

   **스니펫을 `--verify-signatures` 로 만들었다면 `resolve-test` 의 성공은 재현이 아닙니다.** 그 스니펫은 서명 검증을 켜고 서명 주체를 엄격하게 확인하는 옵션으로 해석하는데, `resolve-test` 는 그 옵션 없이 해석합니다. CI 에서만 실패한다면, 만들어진 스니펫에 적힌 해석 명령을 **옵션까지 그대로**(netrc 지정과 서명 관련 옵션 포함) 로컬에서 실행해 재현합니다.
   출력의 판정이 `[성공]` 이어야 합니다. `swift` 나 `xcodebuild` 가 없거나 프로젝트 종류를 알 수 없으면 `[건너뜀]` 을 내고 **종료 코드 0 으로 끝납니다** — 이것은 검증하지 못한 것이므로 성공으로 보고하지 않고, 해석을 실행할 수 있는 컴퓨터에서 다시 합니다.
   CI 에서도 같은 명령을 단계로 넣으면 실패 지점이 로그에 남습니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 다음 도구로 같은 일을 할 수 있습니다. 도구는 받은 내용만 보고 파일을 쓰지 않습니다 — 결과를 적용하는 것은 에이전트와 사용자의 몫입니다.

- `ci-snippet` — `ci generate --json` 과 같은 결과(파일 이름·본문·주의 사항)를 돌려줍니다.
- `analyze-graph` — CI 가 남긴 `Package.resolved` 를 받아 충돌을 찾습니다.
- `no-github-check` — 공개 호스트 의존을 검사합니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 사용자 수준 자격 증명·신뢰 변경(`login`, `trust install`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다. 요청 범위 안의 프로젝트 로컬 CI 파일 생성(`ci generate --output`)은 별도 재확인 없이 진행하되, 저장소의 워크플로 변경·머지 승인 규칙을 따릅니다.
- 기존 설정 파일을 통째로 덮어쓰지 않습니다. `ci generate` 는 병합하지 않으므로, 이미 있는 CI 설정에는 필요한 부분만 손으로 합칩니다.
- 레지스트리 주소는 `https` 만 씁니다.
- CI 로그를 인용할 때 토큰·netrc 내용·내부 호스트가 섞여 있지 않은지 확인합니다.
- 워크플로 파일을 바꾸는 변경은 코드 변경과 분리된 PR 로 올리는 저장소 규칙이 있으면 따릅니다.

## Expected outputs (기대 산출물)

- 플랫폼의 CI 설정 파일(또는 그 내용).
- 등록해야 할 CI 변수의 이름 목록(값 없음).
- 진단의 경우: 실패 단계, 원인, 고칠 방법.

## Common failure modes (흔한 실패 양상)

- CI 변수가 등록되지 않았거나 이름이 달라 401 이 납니다.
- 계속 켜져 있는 러너에서 이 job 뒤의 다른 job 들이 인증에 실패합니다 → 이전 CLI로 생성한 스니펫의 뒤처리가 `~/.netrc` 를 통째로 지웠는지 확인합니다(3번).
- macOS 러너에서 토큰을 새로 넣었는데도 401 이 납니다 → Keychain 의 예전 항목(1번의 Xcode 안내).
- fork 에서 온 PR 에는 시크릿이 주어지지 않아 인증이 실패합니다(플랫폼의 정상 동작).
- CI 캐시의 오래된 `Package.resolved`·SwiftPM 캐시가 새 설정을 가립니다.
- 설정과 해석은 성공했는데 job 이 공개 호스트 검사에서 실패합니다 → 의존성이 아직 공개 URL 로 선언되어 있습니다(위 1번의 안내).
- 패키지가 저장소 루트에 없는데 `--package-path` 를 주지 않았습니다.
- Xcode 프로젝트만 있는 저장소에 (Xcode Cloud 가 아닌 플랫폼의) 스니펫을 그대로 써서 `swift package resolve` 가 실패합니다.
- 러너가 레지스트리 호스트에 닿지 못합니다(사내망, 프록시).

## How to report (보고 방법)

- 만든 파일과 등록할 변수 이름.
- 실패의 경우 «어느 단계에서, 무엇 때문에»를 한 줄로, 그 근거가 된 로그 줄과 함께.
- 확인하지 못한 것(예: CI 에서 실제로 돌려 보지 못함)을 따로 적습니다.
