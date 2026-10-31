# Phase 15 엔터프라이즈 배포: spec

수용 기준의 정본은 이슈 본문(#125, #126, #127, #128, #129, #130, #131)이다. 여기에는 실행 결정만 적는다.

## 결정

- Phase 14 수용 뒤에 최신 main을 통합한다.
- Kubernetes 검증은 소유 자원만 쓰고 끝나면 회수한다. `.agent/goal-20261027/helm-kind-stage`(커밋되지 않은 로컬 작업물)의 `FULL_PROFILE_IMPLEMENTED`는 실행 증거가 있을 때만 켠다.
- SSO는 PR #449의 `docs/enterprise-identity-plan.md`에 있는 OIDC 우선 정책을 따른다.

## 재개 시 먼저 처리할 지적

`.agent/goal-20261027/helm-kind-stage`의 preload 파일 해시는 감사 요청 값과 같다(2026-10-31 확인, `preload_images.py` `fb2da1ca`). 따라서 다음 2건은 미수정이다.

- P1: preload 실행 전에 TERM, HUP 핸들러가 없어 취소 시 인증 자식과 사본이 남을 수 있다.
- P2: 이미지 삭제 직후 중단되면 복구를 재시도할 수 없다.

FULL profile은 꺼져 있어 지금 실행 위험은 없다. 활성화 전에 회귀 테스트와 함께 수정한다.

## 공통 규칙

작업 방식, 머지 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 검증

- `helm lint`, `helm template` 양성과 음성 fixture
- kind 설치, API와 Worker 기동, SwiftPM 해석
- Compose health, TLS, 인증, 아티팩트, 백업 복구
- 문서 링크 검사
