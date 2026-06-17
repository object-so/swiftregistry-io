# scripts — 개발 · 운영 스크립트

로컬 개발, 데이터 시드, 백업/복구, 계약 생성, 릴리스 등 반복 작업을 자동화하는 스크립트 모음입니다. 대부분 루트 `Makefile`의 타깃이 이 스크립트들을 호출합니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 디렉터리는 아직 비어 있습니다. 스크립트는 필요해지는 페이즈에 맞춰 추가됩니다(아래 표 참고). 스크립트가 없는 동안 대응하는 `make` 타깃은 자동으로 안내 메시지를 출력하고 건너뜁니다.

## 계획된 스크립트

| 스크립트 | 용도 | 연계 make 타깃 | 추가 시점 |
|---|---|---|---|
| `dev-up.sh` | 로컬 스택 기동 (postgres · redis · minio · mailpit · api · worker · web) | `make dev` | Phase 0 |
| `dev-down.sh` | 로컬 스택 중지 | `make dev-down` | Phase 0 |
| `seed.sh` | 데모 데이터 시드 (org · scopes · packages · releases) | `make seed` | Phase 1 |
| `generate-openapi.sh` | 백엔드에서 OpenAPI 스펙 생성 → `contracts/openapi` | `make openapi` | Phase 2 |
| `backup-postgres.sh` | PostgreSQL을 S3로 백업 | `make backup` | Phase 13 |
| `restore-postgres.sh` | S3 백업에서 PostgreSQL 복구 | — | Phase 13 |
| `release.sh` | 릴리스 보조 (CHANGELOG → 태그/GitHub Release) | — | Phase 13 전후 |

현재 루트 `Makefile`은 `dev`/`dev-down`/`seed`/`openapi`/`backup`을 위 스크립트(또는 `docker-compose.yml`)가 있을 때만 실행하도록 self-guard 되어 있어, 초기 페이즈에도 저장소가 동작합니다.

## 실행 메모

```bash
make help         # 사용 가능한 모든 작업 보기
make dev          # dev-up.sh / docker-compose.yml (있으면) 기동
make seed         # scripts/seed.sh (있으면) 실행
make openapi      # scripts/generate-openapi.sh (있으면) 실행
make backup       # scripts/backup-postgres.sh (있으면) 실행
```

- 스크립트는 루트 `.env`(direnv로 로드)의 환경변수를 사용합니다(`DATABASE_URL`, `S3_*`, `AWS_REGION`/`AWS_PROFILE` 등).
- 백업/복구는 `S3_BUCKET_ARTIFACTS`와 AWS 자격증명을 사용하며, `infra/enterprise/backup-restore`의 절차와 연계됩니다.
- 새 스크립트를 추가할 때는 실행 권한을 부여하고(`chmod +x`), 대응하는 `make` 타깃의 가드 조건과 맞춥니다. 시크릿은 스크립트에 하드코딩하지 않습니다.
