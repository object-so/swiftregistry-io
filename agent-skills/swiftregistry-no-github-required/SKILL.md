---
name: swiftregistry-no-github-required
description: SwiftPM 빌드가 GitHub 등 외부 호스트 없이 동작하도록 검증합니다. denied hosts 정책, 내부 mirror, JFrog 백엔드, binary artifact proxy를 구성하고, 모든 의존성 해석에 대해 pass/fail 리포트를 생성합니다.
---

# swiftregistry-no-github-required

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 차단 정책·미러·CLI(`swiftregistry`) 동작에 맞춰 채워집니다.

보안/에어갭 네트워크에서 SwiftPM 빌드가 GitHub를 비롯한 외부 호스트에 직접 접근하지 않고 완결되는지 보장하는 스킬입니다. 차단 정책을 정의하고, 내부 mirror/JFrog/binary artifact proxy로 공급원을 대체한 뒤, 의존성별 pass/fail 리포트를 생성합니다.

## When to use (언제 사용)

- 조직 정책상 빌드가 GitHub 직접 접근 없이 동작해야 함을 증명해야 할 때.
- 에어갭/제한 네트워크로 전환하기 전에 의존성 공급원을 모두 내부로 대체할 때.
- 빌드가 여전히 외부 호스트로 나가는지 감사(audit)해야 할 때.
- 컴플라이언스 리포트로 "no-github" 상태를 제출해야 할 때.

연계: 공급원 구성은 `swiftregistry-xcode-setup`/`swiftregistry-enterprise-jfrog`, CI 실패 진단은 `swiftregistry-ci-diagnostics`.

## Inputs needed (필요 입력)

- denied hosts 목록(예: `github.com`, `raw.githubusercontent.com`, 기타 외부 호스트).
- 내부 mirror / JFrog / binary artifact proxy 엔드포인트와 인증(환경변수/keychain).
- 대상 `Package.swift` / `Package.resolved`.
- 검증 모드(빌드 그래프 정적 분석 vs 실제 해석 관찰).

## Step-by-step workflow (요지)

1. 정책 정의: denied hosts와 허용 공급원(레지스트리/미러/JFrog/proxy)을 명시합니다.
2. 공급원 대체: 모든 의존성이 내부 공급원으로 매핑되도록 mirror/JFrog/binary artifact proxy를 구성합니다.
3. 정적 분석: 의존성 그래프를 훑어 외부 호스트로만 닿는 항목을 사전 식별합니다.
4. 차단 해석: denied hosts를 차단한 상태에서 `swift package resolve`를 실행합니다.
5. 외부 호스트 탐지: 해석/빌드 중 외부 호스트 접근이 발생하는지 관찰합니다.
6. pass/fail 리포트 생성: 의존성별로 통과/실패와 사유, 대체 공급원을 정리합니다.
7. 미통과 항목에 대한 보완(미러 추가/proxy 등록)을 권고합니다.

## Safety constraints (안전 제약)

- 토큰·자격증명을 커밋 대상 파일에 저장하지 않습니다(환경변수/keychain만 사용).
- 외부 호스트로 fallback 가능한 상태를 "pass"로 보고하지 않습니다 — 차단 상태에서 검증해야 합니다.
- 차단 정책 완화(허용 호스트 추가)는 명시적 확인 후에만 적용합니다.
- 검증용 임시 차단 설정을 커밋하지 않습니다.

## Commands (명령어 — Phase 11에서 확정)

- `swiftregistry no-github verify ...`(가칭) — 차단 상태 검증·리포트.
- `swiftregistry mirror ...` / `... proxy ...` — 내부 공급원 구성(가칭).
- `swift package resolve` — 차단 환경에서 해석 관찰.
- `swiftregistry doctor` — 공급원/인증 진단.

## Expected outputs (기대 산출물)

- denied hosts 정책과 내부 공급원 매핑 구성.
- 의존성별 pass/fail 리포트(외부 호스트 접근 0건이면 pass).
- 미통과 항목과 권고 보완책.
- 컴플라이언스 제출용 요약.

## Common failure modes (흔한 실패 양상)

- 일부 의존성이 미러/proxy에 없어 외부 호스트로 fallback.
- binary artifact가 외부 URL을 직접 가리켜 proxy 우회.
- transitive 의존성에서 예상치 못한 외부 호스트 등장.
- denied hosts 누락으로 일부 외부 접근이 탐지되지 않음.
- 내부 공급원 인증 실패로 해석 자체가 막힘(차단과 혼동).

## How to report (보고 방법)

- pass/fail 요약(통과 N건, 실패 M건)과 각 실패의 호스트·사유.
- 외부 호스트 접근 탐지 결과(목록 또는 0건).
- 미통과 의존성에 대한 보완책과 우선순위.
- 자격증명은 노출하지 않습니다.
