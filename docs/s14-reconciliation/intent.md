# s10~s14 대조와 정리: intent

- 작성: 2026-11-04
- 관련: #1, #104, #118, #125, #223, #283, #106, #454
- 하위 feature: [s10](../s10-design-closeout/plan.md), [s11](../s11-legal-values/plan.md), [s12](../s12-billing-renewal/plan.md), [s13](../s13-billing-history/plan.md)

## 왜

s8 대조 뒤에도 기록이 실제 상태와 어긋난다. 지침은 끝난 s0~s8 순서를 현재 우선순위로 적고 있다. #1 본문은 열린 PR 20개를 적지만 실제로는 0개다. #104 체크박스는 갱신되지 않았다. 로컬 브랜치는 70개가 넘는다. s8의 `#1 최종 대조` 항목도 남아 있다.

## 사용자 결정

출처: 2026-11-04 AskUserQuestion. 에이전트가 채팅 결정을 대신 기록함(미인증).

| 항목 | 결정 | 상태 |
|---|---|---|
| 작업 순서 | s10 1단계 → s11 → s12 → s13 → s10 2단계 → s14 | 결정 완료(플랜 승인) |
| 브랜치 | develop 머지 브랜치 삭제. 미머지는 patch-id로 대체를 확인한 경우 SHA 기록 후 삭제 | 결정 완료 |
| 런북 충돌 | AGENTS.md 2절 "미병합 브랜치를 삭제하지 않는다"에 위 조건의 예외 추가 | 결정 완료 |
| PR | 만들지 않고 feature → develop 직접 머지 | 결정 완료 |
| develop→main 승급 | 모든 feature 뒤 AskUserQuestion | 사용자 대기 |

## 범위 밖 (완료 조건 예외, 사용자 대기)

법무 공개와 en/ja 번역, 토스 계약·live 키·콘솔 웹훅(#107, #110, #451), 가입 재개(#544 후속), SAML 실제 IdP, Linux runner kind, #124 Enterprise 게이트웨이, SES 운영 수신 확인, 대시보드 mockMetrics(#222 계열).

## 성공 조건

- 지침이 현재 상태와 맞고, #1에 7개 완료 항목별 대조 코멘트가 있다.
- `git branch -a`에 main과 develop만 남는다(보고된 예외 제외).
