# 러너 분리와 v0.14.0 배포: spec

수용 기준의 정본은 이슈 본문(#530, #533, #534, #535, #354)이다. 여기에는 실행 결정만 적는다.

## 결정

- 순서: #530 → 사용자 확인 후 승급 → main push `ci-success` → 태그·릴리스 → 배포·스모크 → SwiftPM 실측 → 수용 기록 → 스냅샷 삭제.
- 러너 이동을 1시간 안에 끝내지 못하거나 다른 저장소 사용처를 옮길 수 없으면 `ACK_SHARED_DOCKER_DAEMON=1`을 v0.14.0 배포 1회만 쓴다. 위험은 #530에 남긴다.
- 스냅샷은 `~/.swiftregistry-nonroot-snapshots`의 전환 디렉터리만 지운다.
- B-2는 `intent/org-transfer-and-backlog/plan.md`의 복구 실증 항목이다. 90, 240, 316행 부근을 완료로 표시한다.
- 운영 자동 복구는 일부러 장애를 내지 않는다. #354는 합성 근거의 수용 여부를 사용자에게 묻는다.

## 공통 규칙

작업 방식, 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다. 수치는 2026-11-01 조회값이므로 착수 때 다시 조회한다.

## 검증

- `deploy-prod.sh smoke` 통과 수
- `.deployment` checkpoint
- `swift package resolve`와 체크섬
- `ls`로 스냅샷 부재 확인
