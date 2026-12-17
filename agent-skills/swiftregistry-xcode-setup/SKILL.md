---
name: swiftregistry-xcode-setup
description: Xcode 워크스페이스·프로젝트나 SwiftPM 패키지를 Swift Registry 에 연결합니다. swiftregistry setup 으로 registries.json 을 구성하고, login 으로 토큰을 저장하고, doctor 와 resolve-test 로 확인합니다.
---

# swiftregistry-xcode-setup

Xcode 프로젝트(`*.xcodeproj`, `*.xcworkspace`)와 SwiftPM 패키지(`Package.swift`)가 Swift Registry 에서 의존성을 받도록 설정하는 스킬입니다.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- 프로젝트를 처음으로 레지스트리에 연결할 때.
- 레지스트리 설정이 적용되지 않는 것 같을 때(«왜 여전히 GitHub 로 나가는가»).
- 새 개발자 컴퓨터나 CI 러너에 같은 설정을 넣을 때.

다음 경우에는 다른 스킬을 씁니다.

- CI 설정 파일을 만들거나 CI 실패를 진단: `swiftregistry-ci-diagnostics`.
- Git 의존성을 레지스트리로 옮기기: `swiftregistry-registry-migration`.
- 공개 호스트에 기대지 않는지 검증: `swiftregistry-no-github-required`.

## Inputs needed (필요 입력)

- 레지스트리 주소(예: `https://registry.swiftregistry.io`).
- 레지스트리로 보낼 스코프(없으면 기본 레지스트리로 설정합니다).
- 프로젝트 경로.
- 읽기 토큰. 사용자가 직접 입력하거나 환경변수로 넘깁니다. 에이전트가 값을 받아 적지 않습니다.

## Step-by-step workflow (절차)

1. **프로젝트 종류를 확인합니다.** `swiftregistry setup` 은 `Package.swift`, `*.xcworkspace`, `*.xcodeproj` 를 탐지해 스스로 분기합니다. 한 디렉터리에 여러 종류가 있으면 `setup package` 나 `setup xcode` 를 명시하고, Xcode 산출물이 여럿이면 `--path` 로 하나를 가리킵니다.
2. **계획을 봅니다.** 어느 파일을 어떻게 바꿀지 출력합니다.
   ```bash
   swiftregistry setup --path <프로젝트> --url https://registry.example.com --scope <scope> --dry-run
   ```
3. **적용합니다.** 같은 명령에서 `--dry-run` 을 뺍니다. `--scope` 는 여러 번 줄 수 있고, 생략하면 기본 레지스트리로 설정합니다.
4. **토큰을 저장합니다.** 토큰은 netrc(권한 0600)에 저장되고 출력되지 않습니다. 사용자가 자기 터미널에서 실행하게 합니다.
   ```bash
   swiftregistry login --registry https://registry.example.com
   ```
   `--registry` 에는 **`setup` 의 `--url` 에 준 것과 같은 주소를 그대로** 넘깁니다. 레지스트리가 443 이 아닌 포트를 쓰면(예: `https://registry.example.com:8443`) 포트까지 적어야 합니다. 호스트만 적으면 SwiftPM 이 찾는 것과 다른 이름으로 인증이 선언되어, 토큰을 저장하고도 해석이 인증 없이 나갑니다.
   대화형 입력이 안 되는 환경에서는 `SWIFTREGISTRY_TOKEN` 환경변수나 `--token-stdin` 을 씁니다(프로세스 인자로 토큰을 넘기지 않습니다).
5. **설정을 진단합니다.**
   ```bash
   swiftregistry doctor --path <프로젝트>
   ```
6. **실제로 해석해 봅니다.** SwiftPM 의 의존성 해석을 실행합니다(기본 제한 시간 300초, `--timeout` 으로 바꿉니다).
   ```bash
   swiftregistry resolve-test --path <프로젝트>
   ```
   출력의 판정이 `[성공]` 이어야 합니다. `swift` 나 `xcodebuild` 가 없거나 프로젝트 종류를 알 수 없으면 `[건너뜀]` 을 내고 **종료 코드 0 으로 끝납니다** — 이것은 검증하지 못한 것이므로 성공으로 보고하지 않고, 해석을 실행할 수 있는 컴퓨터에서 다시 합니다. Xcode 프로젝트는 `xcodebuild -resolvePackageDependencies` 로도 확인할 수 있습니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 다음 도구로 같은 일을 할 수 있습니다. 도구는 받은 내용만 보고 파일을 쓰지 않습니다 — 결과를 적용하는 것은 에이전트와 사용자의 몫입니다.

- `setup-instructions` — 위 절차를 프로젝트 종류와 스코프에 맞춘 명령으로 돌려줍니다.
- `generate-registries` — `registries.json` 의 내용을 돌려줍니다(토큰은 넣지 않습니다).
- `generate-mirrors` — `mirrors.json` 의 내용을 돌려줍니다.

두 도구가 함께 돌려주는 경로(`.swiftpm/configuration/…`)는 **SwiftPM 패키지의 위치**입니다. Xcode 워크스페이스·프로젝트는 그 산출물 안의 공유 설정 위치를 읽으므로, Xcode 의 경우에는 내용만 쓰고 놓을 위치는 다음 명령의 `--dry-run` 출력에서 얻습니다(파일을 만들지 않습니다).
```bash
swiftregistry setup xcode --path <산출물> --url https://registry.example.com --scope <scope> --dry-run
swiftregistry mirror add --xcode --path <산출물> --original <원격 URL> --mirror <scope.name> --dry-run
```
패키지 경로에 두면 Xcode 는 그 파일을 읽지 않습니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 사용자 수준 자격 증명·신뢰 변경(`login`, `trust install`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다. 요청 범위 안의 프로젝트 로컬 CI 파일 생성(`ci generate --output`)은 별도 재확인 없이 진행하되, 저장소의 워크플로 변경·머지 승인 규칙을 따릅니다.
- 기존 설정 파일을 손으로 덮어쓰지 않습니다. CLI 가 기존 내용을 읽어 병합하게 둡니다.
- 레지스트리 주소는 `https` 만 씁니다.
- 사용자 수준 설정(`~/.swiftpm/configuration`)보다 프로젝트 수준 설정을 우선합니다. `login` 은 사용자 수준의 netrc 와 `registries.json` 을 고치므로, 실행 전에 그 사실을 알립니다.

## Expected outputs (기대 산출물)

- 프로젝트의 `registries.json`(위치는 `--dry-run` 의 출력이 알려 줍니다).
- `doctor` 의 진단 결과와 `resolve-test` 의 판정(`[성공]`·`[실패]`·`[건너뜀]`).
- 남은 수동 조치 목록(예: 토큰 저장, 매핑되지 않은 스코프).

## Common failure modes (흔한 실패 양상)

- **401** 이 납니다: 토큰이 없거나, 틀렸거나, 만료·폐기되었습니다 → 유효한 토큰으로 `login` 을 다시 합니다. 레지스트리가 443 이 아닌 포트를 쓰는데 `login --registry` 에 포트를 빼지 않았는지도 확인합니다.
- **403** 이 납니다: 응답만으로 토큰이 받아들여졌는지는 알 수 없습니다. 인증 상태는 미확인으로 보고하며 토큰의 유효성·만료·대상 호스트, 패키지/조직 읽기 권한, 프록시·게이트웨이 정책을 함께 확인합니다. 유효한 자격 증명으로 교체해야 하는 경우에는 사용자 수준 변경 절차에 따라 `login` 을 다시 합니다.
- **macOS 에서 `login` 을 했는데도 401 이 계속됩니다.** SwiftPM 은 netrc 보다 Keychain 을 우선할 수 있고, `login` 은 netrc 만 고칩니다. 같은 호스트의 예전 Keychain 항목이 남아 있으면 SwiftPM 이 그 값을 계속 씁니다(`login` 이 이 점을 안내로 출력합니다). 이때는 `login` 을 반복해도 풀리지 않습니다 — 사용자가 Keychain 의 그 호스트 항목을 갱신하거나 지우거나, SwiftPM 이 netrc 를 쓰도록 구성해야 합니다. Keychain 을 에이전트가 직접 고치지 않습니다.
- 스코프 매핑이 빠져 SwiftPM 이 소스 컨트롤로 해석합니다 → `swiftregistry analyze` 가 매핑되지 않은 스코프를 알려 줍니다.
- Xcode 가 이전의 `Package.resolved` 나 캐시를 써서 새 설정이 반영되지 않습니다 → 패키지 캐시를 초기화하고 다시 해석합니다.
- 한 디렉터리에 같은 종류의 Xcode 산출물이 여럿이면 `setup` 이 정렬 순서상 처음 찾은 산출물을 설정하므로 `--path` 로 대상을 지정합니다.

## How to report (보고 방법)

- 바꾼 파일의 경로와 변경 요약.
- `doctor` 와 `resolve-test` 의 결과(성공·실패와 핵심 줄).
- 실행하지 못한 단계와 그 이유(예: 토큰이 없어 `resolve-test` 를 하지 못함).
