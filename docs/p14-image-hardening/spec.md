# 이미지 하드닝과 non-root 전환: spec

수용 기준의 정본은 이슈 본문(#123, #118)이다. 여기에는 실행 결정만 적는다.

## 결정

- PR #527의 runtime baseline(`scripts/deploy-runtime-baseline.py`)을 재사용하고 새 복구 경로를 만들지 않는다.
- 게시한 MinIO 이미지 digest를 consumer에 고정한다. 기존 태그를 재게시하지 않는다.
- 합성 fixture 결과와 운영 증거를 구분해 기록한다.
- 실행 직전에 filesystem 여유와 운영 UID를 재조회한다.

## 공통 규칙

작업 방식, 머지 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 검증

- 이미지 스캔 HIGH/CRITICAL 0
- 운영 복제본에서 UID 전환과 복구 후 인증, 버전, 체크섬 대조
- 배포 후 `deploy-prod.sh` 스모크
