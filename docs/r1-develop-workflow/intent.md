# develop 흐름 전환: intent

- 작성: 2026-11-01
- 관련: #532
- 이력: 삭제한 이전 문서는 [이관표](../r7-reconciliation/migration.md)를 본다.

## 왜

2026-11-01 사용자 결정으로 PR 흐름을 `feature* → develop → main`으로 바꾼다. 승급 게이트는 CI다. 지금 CI는 main push와 PR에서만 돌고 skipped를 통과로 세므로, 코드를 고치지 않으면 검증 없이 승급할 수 있다.

## 성공 조건

- develop push에서 CI가 실행된다
- 변경 필터가 요구한 job이 모두 실행되어 success일 때만 `ci-success`가 성공한다
- 승급 스크립트가 검증 SHA 불일치에서 중단한다
- 규칙 발효 SHA가 #1에 있다

## 범위 밖

- Codex 리뷰와 스레드 게이트(사용자가 제외함)
- GitHub 요금제 변경
