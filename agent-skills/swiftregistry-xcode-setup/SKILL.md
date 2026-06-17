---
name: swiftregistry-xcode-setup
description: Xcode workspace/xcodeproj/Package.swift에 Swift Registry를 연결하도록 SwiftPM 레지스트리 설정을 구성합니다. registries.json/mirrors.json을 작성하고, doctor 진단으로 환경을 점검하며, xcodebuild로 의존성 resolve를 검증합니다.
---

# swiftregistry-xcode-setup

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 CLI(`swiftregistry`)와 SwiftPM/Xcode 동작에 맞춰 채워집니다.

Xcode 프로젝트(`*.xcodeproj` / `*.xcworkspace`)와 순수 SwiftPM 패키지(`Package.swift`)가 GitHub에 직접 접근하지 않고 Swift Registry를 통해 의존성을 resolve 하도록 로컬/CI 환경을 설정하는 스킬입니다.

## When to use (언제 사용)

- Xcode 또는 SwiftPM 프로젝트를 처음으로 Swift Registry에 연결할 때.
- 기존 `.package(url:)` 그래프를 레지스트리 경유로 전환하기 직전에 환경을 준비할 때.
- "왜 SwiftPM이 여전히 GitHub로 나가는가"처럼 레지스트리 설정이 적용되지 않는 문제를 진단할 때.
- CI 러너에 레지스트리 설정·인증을 일괄 주입해야 할 때.

다음 경우에는 다른 스킬을 사용합니다.

- `.package(url:)` → `.package(id:)` 대량 변환: `swiftregistry-registry-migration`.
- CI 빌드 실패의 근본 원인 진단: `swiftregistry-ci-diagnostics`.
- GitHub 완전 차단 검증: `swiftregistry-no-github-required`.

## Inputs needed (필요 입력)

- 레지스트리 base URL (예: `https://registry.swiftregistry.io`).
- 레지스트리 scope/식별자 규칙(어떤 scope를 레지스트리로 보낼지).
- 대상 프로젝트 경로(`Package.swift`, `*.xcodeproj`, `*.xcworkspace`).
- 인증 토큰(환경변수/keychain 경유로만 전달, 평문 파일 금지).
- 미러 정책이 필요한 경우 mirror 대상 매핑(`mirrors.json`).

## Step-by-step workflow (요지)

1. 대상 프로젝트 유형 식별: 순수 SwiftPM 패키지인지, xcodeproj/xcworkspace 기반인지 확인합니다.
2. 레지스트리 설정 작성: `registries.json`(레지스트리 base URL, scope-to-registry 매핑, 보안/서명 정책)을 생성·갱신합니다.
3. 필요 시 `mirrors.json`을 구성해 특정 원격을 레지스트리 또는 내부 미러로 매핑합니다.
4. 인증 구성: 토큰을 keychain 또는 환경변수로 등록하고, 커밋 대상 파일에는 저장하지 않습니다.
5. `swiftregistry doctor`로 설정·인증·연결을 점검합니다.
6. `xcodebuild`/`swift package` resolve로 실제 의존성 해석이 GitHub 직접 접근 없이 성공하는지 검증합니다.
7. 결과를 요약하고, 남은 수동 조치(예: 미해결 scope, 누락 토큰)를 리포트합니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 커밋 대상 파일(`registries.json` 포함)에 평문으로 저장하지 않습니다. 토큰은 keychain 또는 환경변수로만 다룹니다.
- 전역(global) SwiftPM 설정을 덮어쓰기 전에 반드시 백업하고, 변경 범위를 프로젝트 단위로 한정하는 것을 우선합니다.
- 사용자 확인 없이 기존 `mirrors.json`/`registries.json`을 파괴적으로 덮어쓰지 않습니다(머지 우선).
- 레지스트리 base URL은 신뢰된 HTTPS 엔드포인트만 허용합니다.

## Commands (명령어 — Phase 11에서 확정)

- `swiftregistry doctor` — 설정/인증/연결 진단.
- `swiftregistry registry configure` — `registries.json` 작성·갱신(가칭).
- `swiftregistry mirror ...` — `mirrors.json` 매핑 관리(가칭).
- `swift package resolve` / `xcodebuild -resolvePackageDependencies` — 해석 검증.

## Expected outputs (기대 산출물)

- 유효한 `registries.json`(및 필요 시 `mirrors.json`).
- `doctor` 통과 리포트(설정·인증·연결 OK).
- resolve 성공 로그 및 GitHub 직접 접근이 발생하지 않았다는 확인.
- 남은 수동 조치 목록.

## Common failure modes (흔한 실패 양상)

- 토큰 누락/만료로 401·403 발생.
- scope-to-registry 매핑 누락으로 SwiftPM이 계속 GitHub로 fallback.
- xcodeproj가 캐시된 `Package.resolved`를 사용해 새 설정이 반영되지 않음.
- `registries.json` 위치/포맷 오류로 SwiftPM이 설정을 인식하지 못함.
- mirror 매핑 충돌로 예기치 않은 원격이 선택됨.

## How to report (보고 방법)

- 적용한 설정 파일 경로와 변경 요약(머지/신규).
- `doctor` 결과와 resolve 검증 결과(성공/실패, 핵심 로그 발췌).
- 발견된 실패 양상과 권장 후속 조치.
- 자격증명은 절대 노출하지 않고, "토큰 환경변수 구성됨" 수준으로만 보고합니다.
