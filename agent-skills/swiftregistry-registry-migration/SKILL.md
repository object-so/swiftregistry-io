---
name: swiftregistry-registry-migration
description: Git URL 로 선언된 Swift 의존성을 Swift Registry 로 옮깁니다. swiftregistry analyze 로 충돌을 찾고, mirror add 로 원격을 레지스트리로 돌리고, resolve-test 로 확인합니다.
---

# swiftregistry-registry-migration

`.package(url:)` 로 Git 에서 받던 의존성을 레지스트리에서 받도록 옮기는 스킬입니다. 방법은 둘입니다. 매니페스트를 그대로 두고 **미러 매핑**으로 원격을 레지스트리로 돌리거나, 매니페스트를 `.package(id:)` 로 **고쳐 씁니다**.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- 기존 프로젝트의 의존성을 레지스트리 경유로 바꿀 때.
- 같은 패키지가 Git URL 과 레지스트리 식별자 양쪽으로 들어와 충돌할 때.

다음 경우에는 다른 스킬을 씁니다.

- 레지스트리 연결 자체가 아직 안 됨: `swiftregistry-xcode-setup`.
- 옮긴 뒤 공개 호스트 의존이 남았는지 검증: `swiftregistry-no-github-required`.

## Inputs needed (필요 입력)

- 프로젝트 경로(`Package.resolved` 가 있어야 분석할 수 있습니다).
- 옮길 패키지마다 레지스트리 식별자(`scope.name`). 레지스트리에 그 패키지가 실제로 있어야 합니다.
- 어느 방법을 쓸지에 대한 사용자의 결정(미러 매핑 또는 매니페스트 수정).

## Step-by-step workflow (절차)

0. **옮기기 전의 `Package.resolved` 를 따로 보관합니다.** 옮긴 뒤 버전이 달라졌는지 비교하는 데 씁니다(6번). `Package.swift` 와 Xcode 산출물이 함께 있거나 산출물이 여럿이면 `Package.resolved` 도 여럿입니다(`analyze` 가 위치마다 따로 보고합니다). **`analyze` 가 보고하는 위치마다 하나씩, 전부 보관합니다.**
1. **현재 상태를 분석합니다.** 읽기 전용입니다. 충돌이 있으면 0 이 아닌 코드로 끝납니다.
   ```bash
   swiftregistry analyze --path <프로젝트>
   swiftregistry analyze --path <프로젝트> --json   # 기계 판독용
   ```
   보고 내용은 세 가지입니다. 같은 패키지가 Git URL 과 레지스트리 식별자 양쪽으로 선언된 **충돌**(오류), 레지스트리 의존성의 스코프가 `registries.json` 에 **매핑되지 않은 경우**(경고), Git pin 의 스코프가 레지스트리에 매핑되어 있거나 기본 레지스트리가 있어 **레지스트리로도 해석될 수 있는 경우**(경고)입니다.
2. **방법 A: 미러 매핑.** 매니페스트를 고치지 않습니다. 아래 예처럼 레지스트리 식별자로 돌리는 것은 **버전 요구 조건으로 선언된 의존성에만** 씁니다(`branch:`·`revision:` 의존성은 3번의 (가)를 봅니다). 계획을 먼저 봅니다.
   ```bash
   swiftregistry mirror add --path <프로젝트> --original https://github.com/apple/swift-nio --mirror apple.swift-nio --dry-run
   ```
   확인한 뒤 `--dry-run` 을 빼고 적용합니다. 이미 만들어 둔 `mirrors.json` 이 있으면 `swiftregistry mirror import --path <프로젝트> --from <파일> --dry-run` 으로 계획을 보고 같은 방식으로 병합합니다.

   Xcode 프로젝트는 `--xcode` 를 붙이고, **`--path` 를 `analyze` 가 보고한 그 산출물(`*.xcworkspace` 또는 `*.xcodeproj`)로 지정합니다.** 디렉터리에 Xcode 산출물이 여럿인데 `--path` 를 디렉터리로 두면 명령이 그 가운데 하나를 고르므로, 옮기려던 것과 다른 산출물의 설정을 고칠 수 있습니다. **한 번 정한 `--xcode` 와 `--path` 는 이후의 `mirror import`·`mirror doctor` 에도 똑같이 씁니다.** `Package.swift` 가 함께 있는 디렉터리에서 `--xcode` 를 빼면 명령이 패키지 쪽 파일을 보므로, 방금 고친 Xcode 쪽 파일을 점검하지 않고 «이상 없음»이 나옵니다.
   **같은 URL 을 쓰는 독립 설정 위치마다 반복합니다.** 루트의 Swift 패키지와 각 Xcode 산출물이 가진 `mirrors.json` 은 별개입니다. 0·1번에서 확인한 모든 그래프를 기준으로, 해당 URL 을 쓰는 위치를 빠짐없이 열거하고 각각 `mirror add` 또는 `mirror import` 를 적용한 뒤 같은 `--path`·`--xcode` 로 `mirror doctor` 를 실행합니다. 루트에서 한 번 해석이 성공하거나 `analyze` 가 통과해도 매핑이 모두 설치됐다는 증거는 아닙니다(빠진 그래프는 Git 으로 받을 수 있습니다).
3. **방법 B: 매니페스트 수정.** 고치기 전에 두 가지를 확인합니다.

   **(가) 버전 요구 조건.** 레지스트리 식별자 의존성은 시맨틱 버전 요구 조건(`from:`, `exact:`, 범위)만 받습니다. `branch:` 나 `revision:` 으로 선언된 의존성은 대응하는 형태가 없어, 그대로 옮기면 매니페스트가 컴파일되지 않고, 임의로 버전을 고르면 의존성의 의미가 바뀝니다. 그런 의존성은 방법 B 의 대상에서 빼고, 둘 중 하나로 처리합니다. 어느 태그 버전으로 고정할지 사용자의 결정을 받아 버전 요구 조건으로 바꾼 뒤 옮기거나, **내부 Git 서버의 URL 로 가는 미러**(방법 A 에서 `--mirror` 에 Git URL 을 주는 경우)로 둡니다. **레지스트리 식별자로 가는 미러는 쓸 수 없습니다** — `branch:`·`revision:` 요구 조건은 소스 컨트롤에서만 채울 수 있어, 식별자로 돌리면 해석이 실패합니다.

   **(나) 도구 버전.** `Package.swift` 와 **모든 버전별 매니페스트(`Package@swift-*.swift`) 각각의** 첫 줄에서 `swift-tools-version` 을 확인합니다. **`.package(id:)` 는 5.7 이상에서만 쓸 수 있습니다.** 5.7 미만인 매니페스트에는 `.package(id:)` 를 넣지 않습니다 — 그 매니페스트는 그 버전의 Swift 가 골라 읽으므로, 넣으면 그 도구 버전의 빌드가 깨집니다. 그런 매니페스트가 있으면 그 의존성은 방법 A 로 처리하거나, 그 도구 버전의 지원을 그만둘지 사용자의 결정을 받습니다.

   `Package.swift` 가 5.7 미만이면 이 방법은 매니페스트를 깨뜨리므로, 사용자와 상의해 도구 버전을 올리거나(패키지가 지원하는 Swift 의 최저 버전이 올라갑니다) 방법 A 를 씁니다. 그다음 `Package.swift` 의 `.package(url: …)` 를 `.package(id: "scope.name", …)` 로 바꾸고, 타깃의 `.product(name:package:)` 에서 `package` 를 식별자로 맞춥니다. **버전별 매니페스트(`Package@swift-*.swift`) 가운데 도구 버전이 5.7 이상인 것은 똑같이 고칩니다** — `Package.swift` 만 고치면, 그 버전에 해당하는 Swift 도구로 빌드하는 CI 는 계속 Git 에서 받습니다. **이 변환을 해 주는 CLI 명령은 없습니다** — 에이전트가 직접 고치고 diff 를 사용자에게 보여 줍니다. (`swiftregistry migrate` 는 서버의 데이터베이스 마이그레이션이며 이 작업과 무관합니다.)
4. **미러 설정을 점검합니다.** (Xcode 쪽을 고쳤으면 `--xcode` 를 붙입니다.)
   ```bash
   swiftregistry mirror doctor --path <프로젝트>
   ```
5. **먼저 해석하고, 그다음에 분석합니다.** 순서가 중요합니다. `analyze` 는 `Package.resolved` 를 읽는데, 해석을 다시 하기 전의 파일은 옮기기 전의 그래프입니다.
   ```bash
   swiftregistry resolve-test --path <프로젝트>
   swiftregistry analyze --path <프로젝트>
   ```
   `resolve-test` 는 빌드 캐시만 따로 두고 프로젝트를 대상으로 `swift package resolve`(Xcode 는 `xcodebuild -resolvePackageDependencies`)를 실행합니다. 출력의 판정이 `[성공]` 이어야 합니다. `swift` 나 `xcodebuild` 가 없거나 프로젝트 종류를 알 수 없으면 `[건너뜀]` 을 내고 **종료 코드 0 으로 끝납니다** — 이것은 검증하지 못한 것이므로 성공으로 보고하지 않고, 해석을 실행할 수 있는 컴퓨터에서 다시 합니다.
6. **옮기기 전과 버전이 같은지 비교합니다.** 레지스트리 식별자로 바꾸면 SwiftPM 은 그것을 다른 패키지로 보고 버전을 새로 고릅니다. 레지스트리에 있는 릴리스의 집합이 Git 의 태그와 정확히 같지 않으면, 해석이 `[성공]` 이어도 **다른 버전**이 선택될 수 있고 `analyze` 는 버전을 비교하지 않습니다. 5번의 해석을 마친 뒤 0번에서 보관한 `Package.resolved` 와 새 파일에서 패키지마다의 `version` 과 `revision`(있으면 `branch` 도)을 대조하고(보관한 파일이 여럿이면 위치마다 각각), 달라진 것이 있으면 목록으로 보여 주고 사용자의 결정을 받습니다. 이전과 버전 변경을 한 번에 섞지 않습니다. `branch:`·`revision:` 의존성을 내부 Git 미러로 돌린 경우에는 `version` 이 없으므로 **`revision` 을 비교해야** 합니다 — 미러의 브랜치가 원래 저장소와 다른 커밋을 가리키면 해석은 성공하고 버전 비교로는 차이가 보이지 않습니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 다음 도구로 같은 일을 할 수 있습니다. 도구는 받은 내용만 보고 파일을 쓰지 않습니다 — 결과를 적용하는 것은 에이전트와 사용자의 몫입니다.

- `analyze-graph` — `Package.resolved`(와 `registries.json`)의 내용을 받아 충돌과 매핑되지 않은 스코프를 돌려줍니다. 이 컴퓨터의 사용자 수준 설정은 보지 않습니다.
- `generate-mirrors` — 매핑 목록으로 `mirrors.json` 의 내용을 만듭니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 사용자 수준 자격 증명·신뢰 변경(`login`, `trust install`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다. 요청 범위 안의 프로젝트 로컬 CI 파일 생성(`ci generate --output`)은 별도 재확인 없이 진행하되, 저장소의 워크플로 변경·머지 승인 규칙을 따릅니다.
- 기존 설정 파일을 손으로 덮어쓰지 않습니다. CLI 가 기존 내용을 읽어 병합하게 둡니다.
- 레지스트리 주소는 `https` 만 씁니다.
- 매니페스트를 고치는 방법 B 는 되돌리기 쉽게 별도 브랜치·커밋으로 합니다. 고치기 전에 작업 트리가 깨끗한지 확인합니다.
- 레지스트리에 없는 패키지를 식별자로 바꾸지 않습니다. 먼저 `package-info`(MCP)나 레지스트리 대시보드로 존재를 확인합니다.

## Expected outputs (기대 산출물)

- 충돌이 없는 `analyze` 결과.
- `mirrors.json`(방법 A) 또는 `Package.swift` 의 diff(방법 B).
- 성공한 `resolve-test`.

## Common failure modes (흔한 실패 양상)

- 레지스트리에 해당 버전이 없어 해석이 실패합니다 → 미러 요청이나 발행이 먼저 필요합니다.
- 한 패키지를 일부는 URL, 일부는 식별자로 참조해 충돌이 남습니다 → 전이 의존성까지 한쪽으로 맞춥니다(미러 매핑은 전이 의존성에도 적용됩니다).
- `Package.resolved` 가 없어 `analyze` 가 분석하지 못합니다 → 먼저 한 번 해석합니다.
- 식별자의 대소문자·표기가 달라 같은 패키지를 다르게 봅니다.
- `Package@swift-*.swift` 를 빼고 `Package.swift` 만 고쳐, 다른 Swift 버전의 CI 에서만 Git 으로 받습니다. 버전별 매니페스트가 있으면 지원하는 도구 버전마다 해석을 확인해야 하며, 이 컴퓨터에 그 도구가 없으면 확인하지 못했다고 보고합니다.
- 옮긴 뒤 해석은 성공했지만 의존성의 버전이 조용히 올라갔습니다.
- `swift-tools-version` 이 5.7 미만인 매니페스트(버전별 매니페스트 포함)에 `.package(id:)` 를 넣어 매니페스트가 읽히지 않습니다.
- `branch:`·`revision:` 의존성을 식별자로 바꿔 매니페스트가 컴파일되지 않거나, 버전을 임의로 정해 의존성이 바뀝니다.

## How to report (보고 방법)

- 옮긴 패키지 목록(원격 → 식별자)과 쓴 방법.
- 옮기지 못한 패키지와 이유(레지스트리에 없음, 버전 없음).
- `analyze` 와 `resolve-test` 의 전후 결과.
- 옮기기 전후에 버전이 달라진 패키지(없으면 «없음»이라고 적습니다).
