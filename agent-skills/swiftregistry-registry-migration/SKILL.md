---
name: swiftregistry-registry-migration
description: SwiftPM 의존성을 .package(url:)에서 .package(id:)로 마이그레이션합니다. 혼합(url+id) 그래프 충돌을 해소하고, /identifiers?url= 로 식별자를 조회하며, 마이그레이션 리포트와 안전한 롤백 절차를 제공합니다.
---

# swiftregistry-registry-migration

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 CLI(`swiftregistry`)·레지스트리 API·SwiftPM 동작에 맞춰 채워집니다.

기존 Git URL 기반 SwiftPM 의존성(`.package(url:)`)을 레지스트리 식별자 기반(`.package(id:)`)으로 전환하는 스킬입니다. 혼합 그래프 충돌을 감지·해소하고, 변경 전후를 비교한 리포트와 되돌리기 절차를 함께 제공합니다.

## When to use (언제 사용)

- `Package.swift`의 의존성을 URL에서 레지스트리 식별자로 옮기려 할 때.
- 일부는 `url:`, 일부는 `id:`로 선언된 혼합 그래프에서 충돌·중복 해석이 발생할 때.
- 마이그레이션 영향 범위와 변경 항목을 검토 가능한 리포트로 받아야 할 때.
- 마이그레이션이 잘못되어 안전하게 롤백해야 할 때.

선행 조건: 레지스트리 연결·인증은 `swiftregistry-xcode-setup`으로 먼저 구성합니다.

## Inputs needed (필요 입력)

- 대상 `Package.swift` 경로(및 워크스페이스 내 다중 매니페스트 목록).
- 레지스트리 base URL과 인증(환경변수/keychain).
- 마이그레이션 범위(전체 vs 특정 scope/패키지).
- 기존 `Package.resolved`(현재 핀 상태 기준선).

## Step-by-step workflow (요지)

1. 현재 의존성 그래프 인벤토리: 모든 `.package(url:)` / `.package(id:)` 항목과 버전 제약을 수집합니다.
2. 식별자 매핑: 각 URL에 대해 레지스트리 `/identifiers?url=` 를 조회해 후보 식별자를 결정합니다(다중 후보·미존재 케이스 구분).
3. 충돌 분석: 동일 패키지가 url과 id로 동시에 그래프에 들어오는 혼합 충돌을 식별합니다.
4. 변환 계획 수립: 어떤 항목을 `.package(id:)`로 바꾸고 어떤 항목을 보류할지 결정합니다.
5. 매니페스트 편집 및 resolve: 변경 후 의존성을 재해석해 그래프가 일관되게 닫히는지 확인합니다.
6. 마이그레이션 리포트 생성: 변환됨/보류됨/실패 항목, 충돌 해소 내역, `Package.resolved` 차이를 정리합니다.
7. 롤백 자산 보존: 변경 전 `Package.swift`/`Package.resolved` 백업을 남겨 즉시 되돌릴 수 있게 합니다.

## Safety constraints (안전 제약)

- 토큰을 커밋 대상 파일에 저장하지 않습니다(환경변수/keychain만 사용).
- 변경 전 `Package.swift`와 `Package.resolved`를 반드시 백업한 뒤 편집합니다.
- 식별자 매핑이 모호(다중 후보)하거나 미존재이면 자동 변환하지 않고 보류·보고합니다.
- 혼합 충돌을 임의로 강제 해소하지 않고, 해소 규칙을 리포트로 노출한 뒤 진행합니다.

## Commands (명령어 — Phase 11에서 확정)

- `swiftregistry migrate ...` — url→id 변환·리포트 생성(가칭).
- `GET /identifiers?url=<git-url>` — URL에 대한 레지스트리 식별자 조회.
- `swift package resolve` — 변환 후 그래프 재해석.
- `swiftregistry migrate --rollback`(가칭) — 백업 기반 되돌리기.

## Expected outputs (기대 산출물)

- 변환된 `Package.swift`(및 갱신된 `Package.resolved`).
- 마이그레이션 리포트(변환/보류/실패, 충돌 해소 내역, resolved diff).
- 롤백 백업 파일 경로.

## Common failure modes (흔한 실패 양상)

- URL에 대응하는 레지스트리 식별자가 없거나 다중 후보가 존재.
- url/id 혼합으로 동일 패키지가 두 번 해석되는 다이아몬드 충돌.
- 버전 제약 불일치로 resolve 실패.
- URL 정규화 차이(대소문자, `.git` 접미사, 호스트 표기)로 매핑 누락.
- 변환 후 binary target/체크섬 불일치.

## How to report (보고 방법)

- 변환 요약(변환 N건, 보류 M건, 실패 K건)과 각 항목의 사유.
- 충돌 해소 방식과 남은 수동 결정 사항.
- 롤백 절차와 백업 경로.
- 자격증명은 노출하지 않습니다.
