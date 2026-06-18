# Changelog

이 프로젝트의 주목할 만한 모든 변경 사항을 여기에 기록합니다. 형식은
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/)를 따르며, 이 프로젝트는
[Semantic Versioning](https://semver.org/spec/v2.0.0.html)을 준수합니다. 1.0 이전(`0.x`) 버전은 초기
구축 단계의 페이즈 경계에서 태깅합니다(`AGENTS.md` → Releases 참고).

## [Unreleased]

## [0.1.0] - 2026-06-18

**Phase 0 — 저장소·개발 환경 토대.** `make dev` 한 명령으로 전체 로컬 스택(인프라 + api + worker + web)이
기동되고, 다음 페이즈(Core 도메인·DB)를 바로 시작할 수 있습니다.

### Added
- **저장소/워크플로우**: 모노레포 스켈레톤, GitHub 거버넌스 문서(README/LICENSE/CONTRIBUTING/
  SECURITY/CODE_OF_CONDUCT/AGENTS, 한국어 + Mermaid), GitHub Flow + Conventional Commits,
  CI(`ci-success` 게이트, swift:6.1 / Next.js 빌드·테스트), PR/issue 템플릿, CODEOWNERS,
  Dependabot, direnv, Serena 언어 설정(`swift`, `typescript`).
- **로컬 인프라**: `docker-compose.yml`(PostgreSQL/Redis/MinIO/Mailpit) + MinIO 버킷 자동 초기화,
  127.0.0.1 루프백 바인딩, `*_PORT` override, 체크아웃별 프로젝트 격리.
- **서버 (Swift 6)**: `RegistryCore` · `RegistryAPI`(Vapor) · `RegistryWorker` · `swiftregistry` CLI 패키지.
  `/healthz`(liveness) · `/readyz`(DB·Redis·S3 점검), Fluent/PostgreSQL 마이그레이션 +
  `swiftregistry migrate`, `serve`/`migrate`/`--env`.
- **웹 (Next.js)**: App Router + TypeScript + Tailwind v4, i18n ko/en/ja(미들웨어 redirect·무효 locale 404),
  로드 가능한 랜딩 페이지, `/api/healthz`.
- **컨테이너 배선**: api/worker/web Dockerfile + docker-compose 앱 서비스(migrate 게이팅, `/readyz`
  헬스체크). `make dev`로 전체 스택 기동.
- **스크립트**: `scripts/dev-up.sh` · `dev-down.sh` · `seed.sh` 와 Makefile 타깃.

[Unreleased]: https://github.com/jaemyeong/swiftregistry-io/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/jaemyeong/swiftregistry-io/releases/tag/v0.1.0
