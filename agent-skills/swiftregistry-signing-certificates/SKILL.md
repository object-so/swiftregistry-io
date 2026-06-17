---
name: swiftregistry-signing-certificates
description: 패키지 서명 인증서와 API 토큰을 구분해 다룹니다. CSR 생성, Keychain 서명 identity 구성, CI용 파일 기반 서명, trust root 설정, doctor 진단, 인증서·토큰 rotation을 안내합니다.
---

# swiftregistry-signing-certificates

> **스텁 — Phase 11에서 완성.** 이 문서는 골격만 정의한 초안입니다. 명령어·정확한 파일 경로·예시 출력은 Phase 11에서 실제 서명 파이프라인과 CLI(`swiftregistry`)에 맞춰 채워집니다.

Swift Registry의 패키지 서명을 위한 인증서 생애주기를 다루는 스킬입니다. **서명 인증서(코드/패키지 신뢰 증명)** 와 **API 토큰(레지스트리 인증)** 을 명확히 구분하고, CSR 발급부터 Keychain identity, CI 파일 기반 서명, trust root, rotation까지 안내합니다.

## When to use (언제 사용)

- 패키지 publish 시 서명을 처음 설정할 때.
- 서명 인증서와 API 토큰의 역할을 혼동해 인증/서명 오류가 날 때.
- macOS Keychain에 서명 identity를 구성하거나, CI에서 keychain 없이 파일 기반 서명을 해야 할 때.
- trust root(서명 검증 신뢰 앵커)를 설정·배포할 때.
- 인증서/토큰을 주기적으로 교체(rotation)해야 할 때.

## Inputs needed (필요 입력)

- 서명 주체 정보(조직/팀, 키 알고리즘, 유효기간).
- CSR 생성에 사용할 개인키 보관 위치(keychain vs 파일, CI 여부).
- trust root(루트/중간 인증서) 자료.
- API 토큰(서명과 별개 — 환경변수/keychain으로만 전달).
- CI 러너 종류 및 서명 키 주입 방식.

## Step-by-step workflow (요지)

1. 개념 분리 확인: 서명 인증서(신뢰 증명)와 API 토큰(인증)을 구분하고 각각의 용도를 명시합니다.
2. CSR 생성: 개인키를 생성/보호하고 CSR을 만들어 인증서 발급을 요청합니다.
3. identity 구성: macOS에서는 인증서+개인키를 Keychain identity로 가져오고, CI에서는 파일 기반(임시 keychain 또는 파일 키) 서명을 설정합니다.
4. trust root 설정: 검증 측이 서명을 신뢰하도록 trust root를 배포·등록합니다.
5. 서명 검증: 샘플 패키지를 서명하고 trust root로 검증이 통과하는지 확인합니다.
6. doctor 진단: `swiftregistry doctor`로 키·인증서·trust root·토큰 구성 상태를 점검합니다.
7. rotation 계획: 만료/유출 대비 인증서·토큰 교체 절차와 일정을 정리합니다.

## Safety constraints (안전 제약)

- 개인키와 API 토큰을 커밋 대상 파일에 저장하지 않습니다 — keychain/시크릿 저장소/환경변수만 사용합니다.
- CI 파일 기반 서명 시 임시 keychain/임시 파일을 작업 후 즉시 제거하고, 로그에 키 경로·암호를 남기지 않습니다.
- 서명 인증서와 API 토큰을 혼용하지 않습니다(서명용 키로 API 인증 시도 금지, 반대도 금지).
- trust root 변경은 신뢰 범위 확대이므로 명시적 확인 후 적용합니다.

## Commands (명령어 — Phase 11에서 확정)

- `swiftregistry signing csr ...` — CSR 생성(가칭).
- `swiftregistry signing import-identity ...` — Keychain identity 구성(가칭).
- `swiftregistry signing sign ...` / `verify ...` — 서명·검증(가칭).
- `swiftregistry signing trust-root ...` — trust root 등록(가칭).
- `swiftregistry doctor` — 서명/토큰 구성 진단.
- `swiftregistry signing rotate ...` — 인증서/토큰 교체(가칭).

## Expected outputs (기대 산출물)

- 발급된 서명 인증서와 구성된 identity(keychain 또는 파일 기반).
- trust root 등록 결과와 서명 검증 통과 로그.
- `doctor` 진단 리포트(서명·토큰 분리 확인).
- rotation 절차·일정 요약.

## Common failure modes (흔한 실패 양상)

- 서명 인증서와 API 토큰 혼동으로 인증/서명 모두 실패.
- 개인키 누락 또는 keychain 접근 권한 문제로 identity 구성 실패.
- trust root 미배포로 검증 측에서 서명 불신뢰.
- CI 파일 기반 서명에서 임시 keychain unlock 실패.
- 인증서 만료로 publish 거부.

## How to report (보고 방법)

- 구성한 identity 방식(keychain/파일)과 trust root 등록 상태.
- 서명·검증 결과와 `doctor` 진단 요약.
- rotation 권고(만료일·교체 절차).
- 개인키/토큰은 절대 노출하지 않고, 존재·구성 여부만 보고합니다.
