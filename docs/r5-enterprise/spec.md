# Enterprise 배포: spec

수용 기준의 정본은 이슈 본문(#125, #126, #127, #128, #129, #130, #131, #538)이다. 여기에는 실행 결정만 적는다.

## 결정

- kind 검증은 소유 자원만 쓰고 끝나면 회수한다.
- `FULL_PROFILE_IMPLEMENTED`는 실행 증거가 있을 때만 켠다.
- SSO는 PR #449의 OIDC 우선 정책을 따른다.
- 먼저 고칠 지적: `.agent/goal-20261027/helm-kind-stage`의 preload P1(TERM, HUP 핸들러 없음), P2(이미지 삭제 뒤 재시도 불가).

## 공통 규칙

작업 방식, 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다. 수치는 2026-11-01 조회값이므로 착수 때 다시 조회한다.

## 검증

- `helm lint`, `helm template` 양성과 음성
- kind 설치, API와 Worker 기동, SwiftPM 해석
- Compose health, TLS, 인증, 아티팩트, 백업 복구
- 문서 링크 검사
