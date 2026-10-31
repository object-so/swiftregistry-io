# 경계 하드닝과 Phase 14 배포: spec

수용 기준의 정본은 이슈 본문(#122, #354, #118)이다. 여기에는 실행 결정만 적는다.

## 결정

- 태그는 최신 `origin/main`이고 그 SHA의 main push `ci-success`가 성공한 경우에만 만든다.
- 배포는 `docs/operations/pipeline-tiers.md`와 `scripts/deploy-prod.sh`를 따른다.
- 실제 기업 proxy가 없으면 그 항목은 미검증으로 남기고 외부 차단으로 보고한다.

## 공통 규칙

작업 방식, 머지 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 검증

- 쿠키, CSRF, CORS, SSRF 서버 테스트
- 운영 HTTP 헤더와 outbound 경로 확인
- 배포 스모크와 rollback 경로
- `swiftregistry.io` 화면 확인(현재 `favicon.ico` 404 포함)
