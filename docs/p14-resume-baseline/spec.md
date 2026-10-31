# Phase 14 재개 기준선: spec

수용 기준의 정본은 이슈 본문(#123, #128, #377, PR #527)이다. 여기에는 실행 결정만 적는다.

## 결정

- 러너 상태를 먼저 재측정한다. shamshel, lilith는 무거운 빌드에 배정하지 않는다.
- 취소된 run 40993636178은 무변경 재실행을 1회만 허용한다. 다시 실패하면 러너 원인을 진단하고, 통과 목적으로 timeout을 늘리지 않는다.
- PR #527의 Codex Security 값은 `null`이다. Codex 한도가 풀리지 않았으면 AGENTS.md 5절의 독립 대체 리뷰로 현재 head의 Code, Security를 각각 기록한다.
- `.agent/goal-20261027/helm-kind-stage`의 preload 감사 지적 2건(preload 전 TERM 핸들러 미설치, 삭제 후 재진입 불가)은 수정 완료 증거가 없다. 해시와 테스트로 현재 상태를 먼저 판정한다.
- Helm image proof의 직전 실패는 `fb1803a` 기준이다. #526 이후 main에서 다시 실행한다.

## 공통 규칙

작업 방식, 머지 게이트, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 검증

- `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts/tests -v`
- main push `ci-success`와 server job의 실제 테스트 수
- Helm image proof 실행 결과와 소유 자원 부재 확인
- preload 오프라인 테스트: TERM 회귀, 삭제 intent 재진입 회귀
