---
name: swiftregistry-enterprise-jfrog
description: JFrog Artifactory 의 Swift 저장소를 SwiftPM 레지스트리로 연결합니다. swiftregistry jfrog test-auth 로 도달 가능성과 토큰을 점검하고, jfrog generate-config 로 설정을 병합합니다.
---

# swiftregistry-enterprise-jfrog

기업의 JFrog Artifactory Swift 저장소를 SwiftPM 이 레지스트리로 쓰도록 설정하고 연결을 점검하는 스킬입니다.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- 프로젝트를 JFrog 의 Swift 저장소에 연결할 때.
- JFrog 연결이 방화벽·프록시·토큰 가운데 어디에서 막히는지 가려낼 때.

다음 경우에는 다른 스킬을 씁니다.

- JFrog 가 아닌 Swift Registry 에 연결: `swiftregistry-xcode-setup`.
- 패키지 서명 인증서·신뢰 루트: `swiftregistry-signing-certificates`(서버의 TLS 인증서 문제는 그 스킬의 대상이 아닙니다).

## Inputs needed (필요 입력)

- JFrog Swift 저장소의 base URL(절대 `https`, 예: `https://<호스트>/artifactory/api/swift/<저장소>`). 사내망의 호스트는 연결 점검을 쓸 수 없고, 사설 IP 를 직접 적은 주소는 지원하지 않습니다(아래 «실패 양상» 참고).
- 토큰이 들어 있는 **환경변수의 이름**(값이 아닙니다).
- 프로젝트 경로와 스코프.

## Step-by-step workflow (절차)

1. **도달 가능성을 점검합니다(토큰 없이).**
   ```bash
   swiftregistry jfrog test-auth --url <JFrog URL>
   ```
   종료 코드 0 은 엔드포인트가 HTTP 로 응답했다는 뜻입니다(비공개 저장소의 401·403 도 0 입니다). 1 은 차단되었거나 연결할 수 없다는 뜻입니다.
2. **토큰을 점검합니다.** 환경변수의 이름을 넘깁니다.
   ```bash
   swiftregistry jfrog test-auth --url <JFrog URL> --token-env JFROG_TOKEN
   ```
   - 1: 실패(차단, 연결 불가, **토큰 거부**, 2xx 가 아닌 응답). 토큰이 거부된 것은 이 점검이 확정할 수 있습니다.
   - 2: 2xx 이고 토큰이 거부되지 않았지만 **토큰이 유효한지는 확인하지 못함**. 엔드포인트가 익명 접근을 허용하면 틀린 토큰에도 2xx 가 옵니다.

   **지금의 구현에서 토큰을 넘긴 점검은 0 으로 끝나지 않습니다.** 이 점검이 확정할 수 있는 것은 «거부됨»뿐이어서, 유효한 토큰도 2 로 끝납니다. 그러므로 2 는 «거부되지 않음, 유효성은 미확인»으로 보고하고 «토큰이 통했다»로 쓰지 않습니다. 토큰이 실제로 통하는지는 아래의 해석 단계가 확인합니다.
3. **설정의 계획을 봅니다.** 기존 설정에 병합하며 덮어쓰지 않습니다.
   ```bash
   swiftregistry jfrog generate-config --path <프로젝트> --url <JFrog URL> --scope <scope> --dry-run
   ```
   미러 매핑도 함께 넣으려면 `--mirror <원본>=<미러>` 를 반복합니다. Xcode 프로젝트는 `--xcode` 를 붙이고, **`--path` 를 설정하려는 그 산출물(`*.xcworkspace` 또는 `*.xcodeproj`)로 지정합니다.** 디렉터리에 Xcode 산출물이 여럿인데 `--path` 를 디렉터리로 두면 명령이 그 가운데 하나를 고르므로, 의도와 다른 산출물을 설정할 수 있습니다(뒤의 `doctor` 와 `resolve-test` 는 디렉터리의 모든 산출물을 봅니다).
4. **적용합니다.** `--dry-run` 을 뺍니다.
5. **프로젝트의 설정과 연결을 진단합니다.** `--token-env` 를 쓸 때는 토큰을 보낼 호스트를 `--token-host <호스트[:포트]>` 로 반드시 지정합니다. 호스트와 포트가 **모두** 일치하는 레지스트리에만 토큰을 싣고, 포트를 생략하면 443 으로 봅니다. JFrog 주소가 `https://packages.example.com:8443/…` 처럼 다른 포트를 쓰면 `--token-host packages.example.com:8443` 으로 포트까지 적어야 합니다 — 호스트만 적으면 일치하는 레지스트리가 없어 토큰을 보내지 않은 채 점검이 실패합니다.
   ```bash
   swiftregistry doctor --path <프로젝트> --check-connection --token-env JFROG_TOKEN --token-host <호스트[:포트]>
   ```
6. **SwiftPM 이 쓸 자격 증명을 저장합니다.** `generate-config` 는 인증 방식을 설정 파일에 선언할 뿐이고 토큰을 저장하지 않습니다. `doctor --check-connection` 은 환경변수의 토큰을 직접 쓰지만 SwiftPM 의 해석은 netrc 를 봅니다. 이 단계를 빼면 비공개 저장소의 해석이 401 로 끝납니다. 토큰을 명령 줄에 적지 않도록 표준 입력으로 넘깁니다.
   ```bash
   printf '%s' "$JFROG_TOKEN" | swiftregistry login --registry <JFrog URL> --token-stdin
   ```
   사용자 수준의 netrc 를 고치는 일이므로 사용자가 자기 터미널에서 실행하게 합니다.
7. **해석을 확인합니다.** `swiftregistry resolve-test --path <프로젝트>`. **해석의 성공이 토큰을 확인해 주는 것은, 이 프로젝트가 그 JFrog 저장소의 비공개 패키지를 실제로 받을 때뿐입니다.** 프로젝트에 그 저장소에서 오는 의존성이 없거나 그 패키지들이 익명 읽기를 허용하면, 토큰이 틀려도 해석은 성공합니다. 그런 경우 토큰은 «확인하지 못함»으로 보고합니다(2번의 `test-auth` 도 유효성을 확정하지 못합니다). 확인이 필요하면 그 저장소의 비공개 패키지 하나를 의존성으로 가진 프로젝트에서 해석해 봅니다. 출력의 판정이 `[성공]` 이어야 합니다. `swift` 나 `xcodebuild` 가 없거나 프로젝트 종류를 알 수 없으면 `[건너뜀]` 을 내고 **종료 코드 0 으로 끝납니다** — 이것은 검증하지 못한 것이므로 성공으로 보고하지 않고, 해석을 실행할 수 있는 컴퓨터에서 다시 합니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 다음 도구로 같은 일을 할 수 있습니다. 도구는 받은 내용만 보고 파일을 쓰지 않습니다 — 결과를 적용하는 것은 에이전트와 사용자의 몫입니다.

이 작업 전용의 MCP 도구는 없습니다. 설정 파일의 내용만 필요하면 `generate-registries` 와 `generate-mirrors` 를 쓸 수 있습니다(연결 점검은 CLI 로 합니다).

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 사용자 수준 자격 증명·신뢰 변경(`login`, `trust install`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다. 요청 범위 안의 프로젝트 로컬 CI 파일 생성(`ci generate --output`)은 별도 재확인 없이 진행하되, 저장소의 워크플로 변경·머지 승인 규칙을 따릅니다.
- 기존 설정 파일을 손으로 덮어쓰지 않습니다. CLI 가 기존 내용을 읽어 병합하게 둡니다.
- 레지스트리 주소는 `https` 만 씁니다.
- 토큰은 환경변수의 **이름**으로만 넘깁니다(`--token-env`). 명령 줄에 값을 적지 않습니다.
- `swiftregistry jfrog sync` 는 아직 동작하지 않는 자리 표시입니다. 동기화가 된 것처럼 보고하지 않습니다.

## Expected outputs (기대 산출물)

- `test-auth` 의 두 결과(도달 가능성, 토큰)와 종료 코드.
- 병합된 `registries.json`(과 `mirrors.json`).
- `doctor --check-connection` 과 `resolve-test` 의 결과.

## Common failure modes (흔한 실패 양상)

- **호스트 이름이 사설 주소로 해석됩니다(사내망의 Artifactory).** 이 경우 막히는 것은 **CLI 의 연결 점검뿐**입니다. `jfrog test-auth` 와 `doctor --check-connection` 은 사설·루프백·링크로컬 주소로 해석되는 호스트에 요청을 보내지 않고 정책으로 차단해 1 로 끝납니다. 방화벽 문제가 아니며 네트워크를 바꿔도 풀리지 않습니다. 그러나 `jfrog generate-config` 는 호스트 이름으로 된 주소를 받고(아래 항목의 `.local` 류는 예외입니다), 실제 해석은 SwiftPM 이 하므로 사내망에서는 닿습니다. 그러므로 **1·2·5번(점검)은 «이 CLI 로는 점검할 수 없음»으로 보고하고 건너뛴 뒤, 3·4번(설정), 6번(로그인), 7번(해석)을 진행합니다.** 연결과 토큰은 7번의 해석 결과로 확인합니다(토큰은 아래 7번의 조건을 채울 때만 확인된 것입니다). 그 호스트가 조직이 신뢰하는 내부 주소인지는 사용자에게 확인을 받습니다.
- **주소가 사설 IP 리터럴이거나, `localhost`·`*.localhost`·`*.local` 로 끝나는 이름입니다**(예: `https://10.0.0.5/…`, `https://artifactory.corp.local/…`). 이 경우에는 `jfrog generate-config` 도 주소를 거부합니다(이름이 어디로 해석되는지와 무관하게 이름만 보고 거부합니다). CLI 가 지원하지 않는 구성이므로 그대로 보고합니다. 진행하려면 이 형태들에 해당하지 않는 DNS 이름(예: 조직 도메인 아래의 별칭)이 그 서버를 가리키고 있어야 하며, 그런 이름을 만드는 것은 조직의 네트워크 담당자가 할 일입니다.
- 사내 프록시·방화벽이 막아 `test-auth` 가 1 로 끝납니다(호스트가 공개 주소인데도) → 네트워크 담당자에게 넘길 정보(호스트, 포트)를 정리합니다.
- 서버의 TLS 인증서가 사설 CA 로 발급되어 연결이 실패합니다 → 그 CA 를 **운영체제의 TLS 신뢰 저장소**에 설치해야 하며, 방법은 플랫폼마다 다르므로 조직의 IT 절차를 따릅니다. `swiftregistry trust install` 은 **패키지 서명**을 검증하는 신뢰 루트를 설치하는 명령이라 TLS 에는 효과가 없고, TLS 용 CA 를 거기에 넣으면 그 CA 가 패키지 서명까지 보증하게 되므로 쓰지 않습니다.
- URL 이 Swift 저장소의 API 경로가 아닙니다(Artifactory 의 UI 주소를 넣은 경우).
- 종료 코드 2 를 «토큰이 통했다»로 읽습니다 → 위 2번의 뜻대로 보고합니다.
- `login` 단계를 빼서 `doctor --check-connection` 은 통과하는데 해석이 401 로 실패합니다.
- **macOS 에서 `login` 을 했는데도 해석이 401 로 실패합니다.** SwiftPM 은 netrc 보다 Keychain 을 우선할 수 있고, `login` 은 netrc 만 고칩니다. JFrog 호스트의 예전 Keychain 항목이 남아 있으면 SwiftPM 이 그 값을 계속 씁니다(`login` 이 이 점을 안내로 출력합니다). `login` 을 반복해도 풀리지 않습니다 — 사용자가 Keychain 의 그 호스트 항목을 갱신하거나 지우거나, SwiftPM 이 netrc 를 쓰도록 구성해야 합니다. Keychain 을 에이전트가 직접 고치지 않습니다.
- 해석이 **403** 으로 실패합니다: 이 응답만으로 토큰이 받아들여졌는지는 알 수 없습니다. 인증 상태는 미확인으로 보고하고 토큰의 유효성, 저장소 읽기 권한, 게이트웨이 정책을 함께 확인합니다.

## How to report (보고 방법)

- 종료 코드와 그 뜻을 그대로 적습니다(특히 2).
- 바꾼 설정 파일의 경로와 변경 요약.
- 토큰 값과 내부 호스트의 세부는 적지 않습니다.
