---
name: swiftregistry-signing-certificates
description: 패키지 서명 인증서와 SwiftPM 신뢰 루트를 점검합니다. 발행된 릴리스의 서명·공급망 기록을 확인할 때도 사용합니다.
---

# swiftregistry-signing-certificates

패키지 서명에 쓰는 인증서가 올바른지 진단하고, 서명된 패키지를 검증하는 데 필요한 신뢰 루트를 설치하는 스킬입니다.

명령과 옵션은 `swiftregistry` CLI 의 것입니다. 확신이 없으면 `swiftregistry <하위 명령> --help`(예: `swiftregistry mirror check --help`)로 확인하고, 이 문서와 다르면 CLI 를 따릅니다.

## When to use (언제 사용)

- 서명 인증서가 발행·검증에 쓸 수 있는 상태인지 확인할 때.
- 서명된 패키지를 받을 때 «신뢰할 수 없는 서명자» 오류가 날 때.
- 인증서의 만료가 가까워 교체를 준비할 때.

다음 경우에는 다른 스킬을 씁니다.

- CI 에서의 서명 확인 설정: `swiftregistry-ci-diagnostics`.
- 레지스트리 연결 자체의 문제: `swiftregistry-xcode-setup`.

## Inputs needed (필요 입력)

- 서명 인증서 파일(PEM 묶음 또는 DER). **PEM 묶음은 서명 leaf 인증서를 첫 번째로 두고, 중간 인증서를 leaf 에서 루트 방향으로 잇습니다.** 첫 인증서를 서명자로 진단하므로 root-first·순서 미확인 묶음은 그대로 진단하지 말고 공개 인증서의 순서를 확인해 정렬한 사본을 씁니다. 신뢰 루트는 묶음에 들어 있다고 신뢰되지 않습니다. 별도로 `--trust-root` 나 설치된 신뢰 루트로 지정합니다. **개인 키는 필요하지 않고 받지도 않습니다.**
- 중간 인증서(묶음에 없을 때)와 신뢰 루트(CA 인증서).

## Step-by-step workflow (절차)

1. **인증서를 진단합니다.** 용도(코드 서명), 유효기간, 신뢰 루트까지의 체인, 임박한 만료를 봅니다.
   ```bash
   swiftregistry signing doctor <인증서 파일> --trust-root <루트 CA 파일>
   ```
   - 중간 인증서가 묶음에 없으면 `--intermediate <파일>` 을 leaf 에서 루트 방향 순서로 반복합니다.
   - `--trust-root` 를 생략하면 `--trust-directory`(기본 `~/.swiftpm/security/trusted-root-certs`)의 인증서를 씁니다.
   - **이 진단은 SwiftPM의 기본 신뢰 저장소를 조회하지 않습니다.** SwiftPM은 설정에 따라 기본 신뢰 루트도 포함합니다. 결과가 다르면 승인된 CA 파일을 `--trust-root`로 지정해 진단하고, 같은 정책으로 서명된 패키지를 해석해 확인합니다.
   - `--json` 은 기계 판독용 출력입니다.
   - 거절된 인증서가 하나라도 있으면 0 이 아닌 코드로 끝납니다.
2. **신뢰 루트를 설치합니다(필요할 때).** CA 인증서를 SwiftPM 의 신뢰 루트 디렉터리에 DER 로 설치합니다. 이 컴퓨터의 사용자 수준 설정을 바꾸는 일이므로 사용자에게 확인을 받습니다.
   ```bash
   swiftregistry trust install <CA 인증서 파일>
   ```
   다른 위치에 설치하려면 `--directory <디렉터리>`를 씁니다. SwiftPM 6.4.2에서는 기본 설치 위치를 쓸 때도, 해석에 사용하는 `registries.json`의 서명 설정에 `trustedRootCertificatesPath`를 지정합니다. 값은 DER 파일이 있는 디렉터리의 절대 경로입니다. [신뢰 루트 설정 예제](../../docs/ci-integration.md#서명)에서 레지스트리별 적용 범위를 확인합니다.
3. **다시 진단합니다.** 설치한 뒤 `--trust-root` 없이 `signing doctor` 를 실행해, 설치된 신뢰 루트로 체인이 이어지는지 확인합니다. 2번에서 `--directory` 를 썼으면 여기에 **같은 디렉터리를 `--trust-directory <디렉터리>` 로 넘깁니다** — 빼면 기본 위치를 읽어, 설치가 됐는데도 체인이 이어지지 않는다고 나옵니다.
4. **서명과 발행은 SwiftPM 이 합니다.** 이 CLI 에는 CSR 을 만들거나 패키지에 서명하는 명령이 없습니다. 서명은 `swift package-registry publish` 의 서명 옵션으로 하며, 정확한 옵션은 쓰는 Swift 버전의 `swift package-registry publish --help` 를 따릅니다. 레지스트리는 발행을 받을 때 서명을 검증합니다.

5. **발행된 릴리스의 기록을 조회합니다.** 설치한 CLI의 `signing evidence --help`에서 명령을 확인하고, 조회할 패키지와 버전을 정합니다. 아래 예시는 공개 샘플을 조회합니다.
   ```bash
   swiftregistry signing evidence registry-public-smoke.public-registry-smoke 1.0.0 --registry-url https://registry.swiftregistry.io --json
   ```
   레지스트리 주소는 `REGISTRY_BASE_URL`로도 지정할 수 있습니다. 비공개 릴리스에는 읽기 토큰을 `SWIFTREGISTRY_TOKEN`으로 전달합니다. CMS 기록 여부, 발행 자격, provenance·SBOM 상태와 발행 당시 정책 판정을 읽습니다. 패키지 바이트의 서명은 SwiftPM에 승인된 신뢰 루트를 적용해 검증합니다.

## MCP 도구

MCP 서버(`mcp/`)가 연결되어 있으면 작업에 맞는 도구를 고릅니다.

- `signing-doctor` — 인증서·중간 인증서·신뢰 루트의 PEM 을 받아 같은 진단을 돌려줍니다. **넘겨준 신뢰 루트만** 쓰고 이 컴퓨터에 설치된 신뢰 루트는 보지 않으므로, 설치 상태를 확인하려면 CLI 를 씁니다.
- `package-info` — 릴리스 `version`과 `includeSupplyChain: true`를 지정해 발행 당시 공급망 기록을 조회합니다. `REGISTRY_BASE_URL`과 권한 있는 읽기 토큰 `SWIFTREGISTRY_TOKEN`이 필요합니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 채팅, 로그, 커밋 대상 파일에 적지 않습니다. 보고에는 «토큰 환경변수 구성됨» 수준으로만 씁니다.
- `--dry-run` 을 지원하는 명령(`setup`, `mirror add`·`import`, `jfrog generate-config`)은 먼저 계획을 보고, 사용자에게 보여 준 뒤 적용합니다. `--dry-run` 이 없는 사용자 수준 자격 증명·신뢰 변경(`login`, `trust install`)은 무엇을 바꾸는지 설명하고 확인을 받은 뒤 실행합니다. 요청 범위 안의 프로젝트 로컬 CI 파일 생성(`ci generate --output`)은 별도 재확인 없이 진행하되, 저장소의 워크플로 변경·머지 승인 규칙을 따릅니다.
- 기존 설정 파일을 손으로 덮어쓰지 않습니다. CLI 가 기존 내용을 읽어 병합하게 둡니다.
- 레지스트리 주소는 `https` 만 씁니다.
- **개인 키를 읽거나, 옮기거나, 출력하지 않습니다.** 진단에는 인증서(공개 정보)만 씁니다. 사용자가 개인 키를 붙여 넣으면 쓰지 말고 폐기·교체를 권합니다.
- SwiftPM 서명 정책에 신뢰 루트를 연결하면 해당 정책이 적용되는 패키지의 서명 체인을 그 CA로 검증합니다. 출처가 확인된 CA만 사용합니다. `trust install` 에는 `--dry-run` 이 없으므로, 어느 파일을 어느 디렉터리에 설치할지 알리고 확인을 받은 뒤 실행합니다.
- 이 신뢰 루트는 **패키지 서명**용입니다. 서버의 TLS 인증서를 믿게 하려고 TLS 용 CA 를 여기에 설치하지 않습니다(효과가 없고, 그 CA 가 패키지 서명까지 보증하게 됩니다).

## Expected outputs (기대 산출물)

- 인증서마다의 판정과 진단(등급, 제목, 세부).
- 설치한 신뢰 루트의 목록과 위치.

## Common failure modes (흔한 실패 양상)

- 인증서의 용도가 코드 서명이 아닙니다.
- 중간 인증서가 빠져 체인이 신뢰 루트로 이어지지 않습니다 → `--intermediate` 로 넘깁니다.
- 서명 루트 파일과 SwiftPM 설정의 절대 경로를 확인합니다. 파일이 필요하면 `trust install`로 설치한 뒤 해당 경로를 설정합니다. SwiftPM 기본 신뢰 저장소의 적용 조건도 확인합니다.
- 인증서가 만료되었거나 곧 만료됩니다.
- 이 진단의 범위에는 폐기 확인이 없습니다. SwiftPM의 인증서 폐기 검사 설정과 레지스트리의 서명자 차단 상태를 각각 확인합니다.

## How to report (보고 방법)

- 인증서마다 판정과 진단 제목을 그대로 옮깁니다.
- 설치·변경한 것과, 사용자의 확인을 기다리는 것.
- 폐기 여부를 확인하지 못했다는 점을 함께 적습니다.
