# Phase 15 엔터프라이즈 배포: spec

수용 기준의 정본은 이슈 본문(#125, #126, #127, #128, #129, #130, #131)이다. 여기에는 실행 결정만 적는다.

## 결정

- Phase 14 수용 뒤에 최신 main을 통합한다.
- Kubernetes 검증은 소유 자원만 쓰고 끝나면 회수한다. `FULL_PROFILE_IMPLEMENTED`는 실행 증거가 있을 때만 켠다.
- SSO는 spec D25의 OIDC 우선 정책을 따른다.

## 공통 규칙

작업 방식, 머지 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 검증

- `helm lint`, `helm template` 양성과 음성 fixture
- kind 설치, API와 Worker 기동, SwiftPM 해석
- Compose health, TLS, 인증, 아티팩트, 백업 복구
- 문서 링크 검사
