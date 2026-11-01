# develop 흐름 전환: spec

수용 기준의 정본은 이슈 본문(#532)이다. 여기에는 실행 결정만 적는다.

## 결정

- 기준 SHA는 생성 직전 main을 재조회해 정한다. `b16a961`은 2026-11-01 값이다.
- 부트스트랩: 러너 용량 재측정 → main push `ci-success` 확인 → develop 생성 → 트리거를 포함한 전환 커밋 push → develop `ci-success` 확인 → 발효. 발효 전 게이트는 해당 SHA의 CI 성공이다.
- CI 대기는 30분 뒤 진단하고 추가 30분 뒤 사용자에게 보고한다.
- `deploy-prod.sh`, `release.yml`, `helm-image-proof.yml`, MinIO publish는 main push를 요구하므로 고치지 않는다.
- `ci.yml`의 ref 단위 취소가 develop에서 판정을 지우지 않게 한다.
- 승급은 fast-forward만 쓰고 승급 전에 사용자에게 묻는다.
- 문서 전용 변경의 허용 job 집합을 따로 정한다.

## 공통 규칙

작업 방식, 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다. 수치는 2026-11-01 조회값이므로 착수 때 다시 조회한다.

## 검증

- `python3 -m unittest discover -s scripts/tests`
- `test_ci_policy.py`에 skipped 거부 회귀 테스트, 게이트를 일부러 틀리게 해 실패 확인
- develop 실제 push run 조회
- 승급 스크립트 dry-run과 SHA 불일치 중단
