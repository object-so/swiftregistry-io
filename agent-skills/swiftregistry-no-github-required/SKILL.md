---
name: swiftregistry-no-github-required
description: 빌드가 github.com 같은 공개 호스트에 직접 기대지 않는지 검증합니다. swiftregistry mirror check 로 Package.resolved 를 검사하고, 위반을 미러 매핑이나 레지스트리 식별자로 해소합니다.
---

# swiftregistry-no-github-required

의존성이 공개 호스트(github.com 등)를 직접 가리키지 않는지 검사하고, 가리키는 것을 레지스트리·내부 미러로 돌리는 스킬입니다. 에어갭 환경이나 공급망 통제가 필요한 조직을 위한 것입니다.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- «GitHub 없이 빌드된다»를 검증하거나 CI 게이트로 강제할 때.
- 어떤 의존성이 아직 공개 호스트에서 오는지 목록이 필요할 때.

다음 경우에는 다른 스킬을 씁니다.

- 발견된 의존성을 레지스트리로 옮기는 작업 전체: `swiftregistry-registry-migration`.
- CI 설정 파일 만들기: `swiftregistry-ci-diagnostics`.

## Inputs needed (필요 입력)

- 프로젝트 경로(`Package.resolved` 가 있어야 합니다).
- 정책: 공개 호스트 의존을 **전부** 위반으로 볼지, **미러로 해소되지 않는 것만** 위반으로 볼지.
- 두 번째 정책이면 **미러 맵 파일**. 이것은 SwiftPM 의 `mirrors.json` 과 **다른 형식**입니다. `mirrors.json`(`mirror add` 나 MCP 의 `generate-mirrors` 가 만드는 것)을 그대로 넘기면 읽지 못합니다.
  ```json
  {"mappings": [{"repositoryURL": "https://github.com/apple/swift-nio", "scope": "apple", "name": "swift-nio"}]}
  ```
  `mirrors.json` 에서 이 파일을 만들어 주는 명령은 없습니다. 원격마다 레지스트리의 `scope` 와 `name` 을 적어 직접 작성합니다.

## Step-by-step workflow (절차)

0. **(`--fail-on-registry-miss` 정책일 때) 미러 맵의 매핑이 프로젝트의 `mirrors.json` 에 실제로 걸려 있는지 먼저 확인합니다.** 이 정책의 검사는 미러 맵 파일만 보고 판정합니다. 미러 맵에는 매핑이 있는데 프로젝트의 `mirrors.json` 에는 없으면, SwiftPM 은 공개 호스트에서 그대로 받는데도 검사는 통과합니다. 미러 맵의 항목마다 `swiftregistry mirror add … --dry-run` 으로 계획을 봐서 이미 있는지 확인하고(Xcode 쪽은 산출물마다), 없는 것은 3번의 방법으로 추가한 뒤 진행합니다. 이 확인을 하지 못했으면 검사 통과를 «공개 호스트에서 받지 않는다»로 보고하지 않고, 6번(공개 호스트를 막은 환경에서 빌드)까지 해야 합니다.
1. **먼저 해석해 `Package.resolved` 를 현재 매니페스트에 맞춥니다.** 이 검사는 `Package.resolved` 의 기록만 봅니다. 매니페스트에 의존성을 더하거나 바꾸고 다시 해석하지 않았다면, 기록이 옛 그래프라서 검사가 통과해도 실제 빌드는 공개 호스트에서 받습니다.
   ```bash
   swiftregistry resolve-test --path <프로젝트>
   ```
   출력의 판정이 `[성공]` 이어야 합니다(`[건너뜀]` 은 종료 코드가 0 이어도 검증하지 못한 것입니다). 해석하지 못한 상태에서는 아래 검사의 통과를 보고하지 않습니다.
2. **검사합니다.** 위반이 있으면 종료 코드 1 로 끝나므로 CI 게이트로 쓸 수 있습니다.
   ```bash
   # 공개 호스트 의존을 전부 위반으로 본다
   swiftregistry mirror check --path <프로젝트> --deny-public-host

   # 미러로 해소되지 않는 공개 호스트 의존만 위반으로 본다
   swiftregistry mirror check --path <프로젝트> --fail-on-registry-miss --mirror-map <미러 맵 JSON>
   ```
   `--json` 은 기계 판독용 출력입니다.
3. **위반을 해소합니다. 방법은 2번에서 쓴 정책에 따라 다릅니다.**

   **`--deny-public-host` 를 썼다면 매니페스트를 고칩니다.** 미러 매핑으로는 이 정책을 통과시킬 수 없습니다. 미러를 걸어도 SwiftPM 은 `Package.resolved` 에 원래의 공개 URL 을 그대로 기록하고, 이 정책은 그 기록을 위반으로 봅니다. `Package.swift` 의 `.package(url: …)` 를 `.package(id: "scope.name", …)` 로 바꿉니다(절차와 주의점은 `swiftregistry-registry-migration` 의 «방법 B»).

   위반이 **`Package.swift` 가 없는 Xcode 프로젝트의 그래프**에서 나왔다면 고칠 매니페스트가 없습니다. 그 의존성은 Xcode 프로젝트에 URL 로 등록되어 있으므로, Xcode 에서 그 패키지 참조를 지우고 레지스트리 식별자로 다시 추가해야 합니다. 이 작업을 해 주는 CLI 명령은 없고 에이전트가 프로젝트 파일을 직접 고치지 않습니다 — 사용자에게 Xcode 에서 하도록 안내하고, 쓰는 Xcode 버전이 레지스트리 식별자로 패키지를 추가하는 것을 지원하는지 먼저 확인하게 합니다. 할 수 없으면 **«이 그래프는 이 정책을 통과시킬 방법이 없다»고 그대로 보고합니다**(정책을 `--fail-on-registry-miss` 로 바꿀지는 사용자가 정합니다).

   **`--fail-on-registry-miss` 를 썼다면 미러 매핑으로 해소할 수 있습니다. 미러 대상은 레지스트리 식별자(`scope.name`)여야 합니다.** 미러 맵 파일은 `repositoryURL`·`scope`·`name` 만 담을 수 있어, 내부 Git 서버의 URL 로 돌린 미러는 표현하지 못합니다. 그런 미러는 SwiftPM 이 실제로 쓰더라도 이 검사에서는 계속 위반으로 나옵니다. 계획을 먼저 봅니다.
   ```bash
   swiftregistry mirror add --path <프로젝트> --original <원격 URL> --mirror <scope.name> --dry-run
   ```
   확인한 뒤 `--dry-run` 을 빼고 적용합니다. `Package.swift` 와 Xcode 산출물이 함께 있는 디렉터리에서 `mirror check` 는 두 그래프를 모두 보고합니다. **위반이 Xcode 쪽 그래프에서 나왔으면 `--xcode` 를 붙이고, `--path` 를 검사 결과가 가리킨 그 산출물(`*.xcworkspace` 또는 `*.xcodeproj`)로 바꿉니다.** `--xcode` 를 빼면 패키지 쪽 `mirrors.json` 을 고치게 됩니다. 디렉터리에 Xcode 산출물이 여럿인데 `--path` 를 디렉터리로 두면 명령이 그 가운데 하나를 고르므로, 위반이 난 것과 다른 산출물을 고칠 수 있습니다. 4번의 `mirror doctor` 에도 같은 `--xcode` 와 `--path` 를 씁니다.

   **같은 URL 을 쓰는 산출물·패키지가 여럿이면 매핑을 그 모두에 추가합니다.** `mirror check` 는 같은 URL 의 위반을 한 번만(처음 발견한 위치로) 보고합니다. 보고된 한 곳에만 매핑을 걸면 나머지는 공개 호스트에서 그대로 받는데, 미러 맵은 하나를 함께 쓰므로 다시 검사하면 통과합니다. 매핑을 미러 맵에 더한 뒤에는 0번의 확인(산출물마다 매핑이 실제로 걸려 있는지)을 다시 합니다. 레지스트리에 그 패키지가 없으면 미러 요청이 먼저입니다(대시보드의 Mirrors 에서 조직 owner 가 요청합니다).
4. **미러 설정을 점검합니다.** `swiftregistry mirror doctor --path <프로젝트>`. Xcode 쪽 설정을 고쳤으면(`mirror add --xcode`) 여기에도 `--xcode` 를 붙입니다.
5. **다시 해석하고, 2번에서 쓴 것과 같은 정책으로 다시 검사합니다.** 정책을 바꾸지 않습니다.
   ```bash
   swiftregistry resolve-test --path <프로젝트>
   swiftregistry mirror check --path <프로젝트> <2번에서 쓴 정책 옵션>
   ```
   `--fail-on-registry-miss` 를 썼다면, 3번에서 더한 매핑을 **미러 맵 파일에도 더한 뒤** 같은 `--mirror-map` 으로 검사합니다. `mirror check` 는 3번이 고친 `mirrors.json` 을 읽지 않고 미러 맵 파일만 봅니다. 이 정책에서는 미러로 돌린 의존성의 공개 URL 이 `Package.resolved` 에 남아 있어도 통과이므로, 여기서 `--deny-public-host` 로 바꿔 검사하면 제대로 해소한 것도 위반으로 나옵니다.
   출력의 판정이 `[성공]` 이어야 합니다. `swift` 나 `xcodebuild` 가 없거나 프로젝트 종류를 알 수 없으면 `[건너뜀]` 을 내고 **종료 코드 0 으로 끝납니다** — 이것은 검증하지 못한 것이므로 성공으로 보고하지 않고, 해석을 실행할 수 있는 컴퓨터에서 다시 합니다.
6. **(선택) 네트워크로 확인합니다.** 이 검사는 `Package.resolved` 의 기록을 봅니다. 빌드 중 실제 연결까지 확인하려면 공개 호스트를 막은 환경(방화벽, 격리된 러너)에서 빌드해 봅니다. **이때 의존성 캐시가 비어 있어야 합니다.** 프로젝트의 `.build`, Xcode 의 DerivedData, SwiftPM 의 저장소·아티팩트 캐시에 예전에 받은 것이 남아 있으면, 빌드가 네트워크에 나가지 않고 성공해 아무것도 확인하지 못합니다. 매번 새로 만들어지는 러너에서 하거나, 빌드 디렉터리와 패키지 캐시를 비운(또는 빈 위치로 지정한) 상태에서 합니다. 캐시를 비우지 못한 채 한 빌드는 네트워크 검증으로 보고하지 않습니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 다음 도구로 같은 일을 할 수 있습니다. 도구는 받은 내용만 보고 파일을 쓰지 않습니다 — 결과를 적용하는 것은 에이전트와 사용자의 몫입니다.

- `no-github-check` — `Package.resolved` 의 내용과 정책(과 미러 매핑)을 받아 같은 검사 결과(`passed`, `violationCount`, `items`)를 돌려줍니다.
- `generate-mirrors` — 매핑 목록으로 `mirrors.json` 의 내용을 만듭니다.
- `import-request` — 미러 요청 도구이지만 **아직 지원하지 않습니다**. 부르면 대시보드에서 요청하라는 안내를 돌려줍니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 명령(`login`, `trust install`, `ci generate --output`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다.
- 기존 설정 파일을 손으로 덮어쓰지 않습니다. CLI 가 기존 내용을 읽어 병합하게 둡니다.
- 레지스트리 주소는 `https` 만 씁니다.
- **통과의 뜻은 쓴 정책에 따라 다릅니다.** 보고할 때 정책을 함께 적고 더 강한 말로 바꾸지 않습니다.
  - `--deny-public-host` 로 통과: `Package.resolved` 에 **이 검사가 아는 공개 호스트**를 가리키는 항목이 없습니다.
- **«공개 호스트»는 고정된 목록입니다**: `github.com`, `gitlab.com`, `bitbucket.org`, `codeberg.org`, `sourceforge.net`. 목록에 없는 공개 호스트(예: 다른 공개 forge, 자체 도메인의 공개 Git 서버)는 위반으로 잡히지 않고, 목록을 바꾸는 옵션은 없습니다. 에어갭 요건처럼 «어떤 공개 호스트도 없다»를 보증해야 하면 `--json` 출력의 항목을 전부 읽어 호스트를 직접 확인합니다.
  - `--fail-on-registry-miss` 로 통과: 공개 호스트를 가리키는 항목이 **남아 있을 수 있고**, 남은 것은 모두 **미러 맵 파일에** 대응하는 항목이 있습니다. «공개 호스트가 기록되어 있지 않다»는 뜻이 아니고, 프로젝트의 `mirrors.json` 에 그 매핑이 걸려 있다는 뜻도 아닙니다(0번에서 따로 확인합니다).
- 어느 정책이든 «네트워크로 나가지 않는다»까지 보증하지 않습니다(빌드 스크립트, 플러그인, 바이너리 타깃의 URL 은 이 검사의 대상이 아닙니다).

## Expected outputs (기대 산출물)

- 검사 결과: 통과 여부, 위반 수, 위반 항목 목록.
- 추가한 미러 매핑.
- 해소하지 못한 의존성과 이유.

## Common failure modes (흔한 실패 양상)

- `Package.resolved` 가 없거나 오래되어 실제 그래프와 다릅니다 → 먼저 해석합니다.
- 전이 의존성이 공개 호스트를 가리킵니다 → 미러 매핑은 전이 의존성에도 적용되므로 매핑을 더합니다.
- 레지스트리에 패키지나 버전이 없어 매핑 뒤 해석이 실패합니다.
- 매니페스트를 고친 뒤 다시 해석하지 않아 옛 `Package.resolved` 로 검사합니다 → 1번을 먼저 합니다.
- `--deny-public-host` 정책인데 미러 매핑만 걸어, 다시 검사해도 위반이 그대로입니다 → 매니페스트를 식별자로 바꿉니다.
- `--fail-on-registry-miss` 정책인데 내부 URL 로 미러를 걸어, 미러 맵에 적을 수 없습니다 → 레지스트리 식별자로 돌립니다.
- 두 정책 옵션을 혼동합니다: `--fail-on-registry-miss` 는 매핑이 있는 공개 호스트 의존을 통과시킵니다.

## How to report (보고 방법)

- 쓴 정책과 명령, 종료 코드.
- 위반 목록(패키지, 가리키는 호스트)과 각각의 처리.
- 검사의 범위(기록 검사인지, 차단 환경에서 빌드까지 했는지)를 명시합니다.
