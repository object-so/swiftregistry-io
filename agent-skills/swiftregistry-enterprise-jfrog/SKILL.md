---
name: swiftregistry-enterprise-jfrog
description: JFrog Artifactory의 Swift 저장소를 백엔드로 사용하도록 SwiftPM/Xcode를 설정합니다. JFrog Swift 저장소 URL과 인증을 구성하고, mirror profile을 정의하며, GitHub 직접 접근이 발생하지 않는지(no-github) 검증합니다.
---

# swiftregistry-enterprise-jfrog

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 JFrog Swift 저장소 동작과 CLI(`swiftregistry`)에 맞춰 채워집니다.

엔터프라이즈 환경에서 JFrog Artifactory의 Swift 저장소를 의존성 공급원으로 사용하도록 SwiftPM/Xcode를 설정하고, 모든 패키지 해석이 GitHub가 아닌 JFrog를 통해 이뤄지는지 검증하는 스킬입니다.

## When to use (언제 사용)

- 조직이 JFrog Artifactory의 Swift 저장소를 표준 패키지 공급원으로 운영할 때.
- SwiftPM/Xcode가 JFrog-backed 레지스트리/미러를 사용하도록 구성해야 할 때.
- 보안 네트워크에서 GitHub 직접 접근이 금지되어 JFrog 경유만 허용해야 할 때.
- mirror profile을 정의해 환경별(로컬/CI/에어갭) 공급원을 전환해야 할 때.

연계: 일반 Xcode/SwiftPM 설정은 `swiftregistry-xcode-setup`, GitHub 차단 종합 검증은 `swiftregistry-no-github-required`를 함께 사용합니다.

## Inputs needed (필요 입력)

- JFrog Swift 저장소 URL(가상/로컬/원격 저장소 구분).
- JFrog 인증(액세스 토큰/identity token — 환경변수/keychain으로만 전달).
- 대상 프로젝트 경로 및 적용 scope.
- mirror profile 정의(환경 이름 → 공급원 매핑).

## Step-by-step workflow (요지)

1. JFrog Swift 저장소 정보 확인: base URL, 인증 방식, 가상/원격 저장소 레이아웃을 파악합니다.
2. JFrog-backed 설정 작성: SwiftPM 레지스트리/미러 설정이 JFrog URL을 가리키도록 구성합니다.
3. 인증 연결: JFrog 토큰을 환경변수/keychain으로 등록합니다.
4. mirror profile 정의: 로컬/CI/에어갭 등 환경별 공급원 매핑을 작성합니다.
5. 해석 검증: `swift package resolve`/`xcodebuild`가 JFrog만 사용해 성공하는지 확인합니다.
6. no-github 검증: 해석 과정에서 GitHub(또는 기타 외부 호스트) 직접 접근이 없었음을 점검합니다.
7. 결과를 리포트하고, fallback 경로가 남아 있으면 차단을 권고합니다.

## Safety constraints (안전 제약)

- JFrog 토큰을 커밋 대상 파일에 평문 저장하지 않습니다(환경변수/keychain만 사용).
- 외부 호스트 fallback이 가능한 상태로 "성공"을 보고하지 않습니다 — no-github 검증을 통과해야 합니다.
- mirror profile 전환 시 기존 설정을 백업하고 환경별로 격리합니다.
- JFrog URL은 신뢰된 HTTPS 엔드포인트만 사용합니다.

## Commands (명령어 — Phase 11에서 확정)

- `swiftregistry mirror profile ...` — mirror profile 정의·전환(가칭).
- `swiftregistry registry configure --jfrog ...` — JFrog-backed 설정(가칭).
- `swiftregistry doctor` — 설정/인증/연결 진단.
- `swift package resolve` / `xcodebuild -resolvePackageDependencies` — 해석 검증.

## Expected outputs (기대 산출물)

- JFrog를 가리키는 유효한 레지스트리/미러 설정과 mirror profile.
- JFrog 경유 resolve 성공 로그.
- no-github 검증 결과(외부 호스트 접근 0건).

## Common failure modes (흔한 실패 양상)

- JFrog 인증 실패(401/403) 또는 토큰 만료.
- 가상/원격 저장소 레이아웃 오해로 식별자 해석 실패.
- mirror 매핑 누락으로 일부 의존성이 GitHub로 fallback.
- 에어갭 환경에서 외부 호스트로의 잔여 네트워크 호출.
- 프록시/TLS 인증서 문제로 JFrog 연결 실패.

## How to report (보고 방법)

- 적용한 JFrog 설정·mirror profile 요약과 파일 경로.
- resolve 결과와 no-github 검증 결과(외부 접근 0건 여부).
- 발견된 fallback 경로와 차단 권고.
- 자격증명은 노출하지 않습니다.
