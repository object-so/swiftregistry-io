# scripts — 개발 · 운영 스크립트

로컬 개발, 데이터 시드, 백업/복구, 계약 생성, 릴리스 등 반복 작업을 자동화하는 스크립트 모음입니다. 대부분 루트 `Makefile`의 타깃이 이 스크립트들을 호출합니다.

## 주요 스크립트

| 스크립트 | 용도 | 실행 |
|---|---|---|
| `dev-up.sh`, `dev-down.sh` | 로컬 스택 기동과 중지 | `make dev`, `make dev-down` |
| `seed.sh` | DB 마이그레이션과 데모 데이터(멱등) | `make seed` |
| `generate-openapi.sh` | OpenAPI 명세 생성 | `make openapi` |
| `promote-develop.sh` | `develop`을 `main`으로 fast-forward 승급 | [`AGENTS.md` 6절](../AGENTS.md#6-승급) |
| `deploy-prod.sh`, `smoke-prod.sh`, `install-deploy-controller.py` | 프로덕션 배포, 스모크, 컨트롤러 설치 | [배포 티어 계약](../docs/operations/pipeline-tiers.md) |
| `backup-prod.sh`, `restore-drill.sh` | S3 백업과 복원 확인 | [백업](../docs/operations/backup.md) |
| `gc-artifacts-prod.sh` | 아티팩트 GC | [아티팩트 GC](../docs/operations/artifact-gc.md) |
| `route53-ddns.sh` | 공인 주소가 바뀌면 DNS 갱신 | [운영 런북](../docs/operations/runbook.md) |

나머지는 CI와 검증용이며 용도는 각 파일의 머리말에 있습니다. 시험은 `tests/`에 있습니다.

## 실행 메모

```bash
make help         # 사용 가능한 모든 작업 보기
make dev          # 로컬 스택 기동
make seed         # 데모 데이터 시드
make openapi      # OpenAPI 명세 생성
```

- 스크립트는 루트 `.env`(direnv로 로드)의 환경변수를 사용합니다(`DATABASE_URL`, `S3_*`, `AWS_REGION`/`AWS_PROFILE` 등).
- 프로덕션 백업과 복구 실증은 `make` 타깃이 아닙니다. 배포 호스트에서 스크립트를 직접 실행하며, 절차는 `docs/operations/backup.md`에 있습니다.
- 새 스크립트를 추가할 때는 실행 권한을 부여하고(`chmod +x`), 대응하는 `make` 타깃의 가드 조건과 맞춥니다. 시크릿은 스크립트에 하드코딩하지 않습니다.
