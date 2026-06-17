---
name: swiftregistry-ci-diagnostics
description: CI에서의 Swift 패키지 해석/빌드 실패를 진단합니다. 레지스트리 토큰, package resolve, xcodebuild, binary target, Package.resolved 일관성을 점검하고, 외부 호스트(GitHub 등) 접근을 탐지해 근본 원인을 짚어냅니다.
---

# swiftregistry-ci-diagnostics

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 CI 환경과 CLI(`swiftregistry`)·SwiftPM 동작에 맞춰 채워집니다.

CI 파이프라인에서 Swift Registry를 사용하는 빌드가 실패할 때 근본 원인을 체계적으로 진단하는 스킬입니다. 토큰·resolve·xcodebuild·binary target·`Package.resolved`·외부 호스트 접근을 순서대로 점검합니다.

## When to use (언제 사용)

- 로컬에서는 되지만 CI에서 패키지 해석/빌드가 실패할 때.
- CI에서 401/403, resolve 타임아웃, binary target 체크섬 불일치가 발생할 때.
- 보안 네트워크 CI에서 GitHub 등 외부 호스트로의 잔여 접근을 찾아야 할 때.
- `Package.resolved`가 CI와 로컬에서 어긋나 비결정적 빌드가 발생할 때.

연계: 환경 구성은 `swiftregistry-xcode-setup`, GitHub 차단 종합 검증은 `swiftregistry-no-github-required`.

## Inputs needed (필요 입력)

- CI 빌드 로그(가능하면 verbose resolve 로그).
- CI 환경의 레지스트리 설정 위치와 토큰 주입 방식.
- 대상 `Package.swift` / `Package.resolved`.
- CI 러너 종류·네트워크 정책(에어갭/프록시 여부).

## Step-by-step workflow (요지)

1. 토큰·인증 점검: CI에 레지스트리 토큰이 올바르게 주입되었는지(환경변수/시크릿), 만료/권한 문제가 없는지 확인합니다.
2. 설정 가시성 확인: CI 컨텍스트에서 `registries.json`/`mirrors.json`이 실제로 인식되는지 점검합니다.
3. resolve 재현: verbose 모드로 `swift package resolve`를 실행해 실패 지점을 특정합니다.
4. xcodebuild 단계 점검: 프로젝트/워크스페이스 해석과 빌드 단계 오류를 분리합니다.
5. binary target 검증: artifact URL·체크섬·접근 가능성을 확인합니다.
6. `Package.resolved` 일관성: CI/로컬 핀 차이와 비결정성 원인을 비교합니다.
7. 외부 호스트 탐지: 해석/빌드 중 GitHub 등 외부 호스트 직접 접근이 있었는지 로그/네트워크로 탐지합니다.
8. 근본 원인과 수정안을 리포트합니다.

## Safety constraints (안전 제약)

- CI 로그·리포트에 토큰·시크릿을 출력하지 않습니다(마스킹 확인).
- 진단 목적의 임시 변경(토큰 평문화 등)을 커밋하지 않습니다.
- "성공"을 보고하기 전에 외부 호스트 접근 0건을 확인합니다(에어갭 정책 준수).
- `Package.resolved`를 무단으로 재생성하지 않고, 변경 전 상태를 보존합니다.

## Commands (명령어 — Phase 11에서 확정)

- `swift package resolve --verbose` — 해석 진단.
- `xcodebuild -resolvePackageDependencies` / 빌드 명령 — 단계 분리.
- `swiftregistry doctor` — 설정/인증/연결 진단.
- `swiftregistry diagnose ci ...`(가칭) — CI 컨텍스트 종합 진단.

## Expected outputs (기대 산출물)

- 실패 단계와 근본 원인 식별.
- 외부 호스트 접근 탐지 결과(접근 목록 또는 0건).
- `Package.resolved` 차이 분석.
- 구체적 수정 권고(토큰/설정/미러/핀).

## Common failure modes (흔한 실패 양상)

- CI 시크릿 미설정/마스킹 실패로 토큰 누락 또는 노출.
- CI 컨텍스트에서 레지스트리 설정 파일이 인식되지 않음.
- binary target artifact 접근 불가 또는 체크섬 불일치.
- `Package.resolved` 불일치로 비결정적 해석.
- 에어갭 정책 위반(잔여 GitHub 접근)으로 차단/타임아웃.

## How to report (보고 방법)

- 실패 단계·근본 원인·수정안을 우선순위로 정리.
- 외부 호스트 탐지 결과와 에어갭 준수 여부.
- 재현 명령과 검증 방법.
- 토큰·시크릿은 마스킹하고 절대 원문 출력하지 않습니다.
