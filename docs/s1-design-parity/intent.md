# 디자인 원본 보존과 대조: intent

- 작성: 2026-11-03
- 관련: #223, #319
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

Claude Design 프로젝트(https://claude.ai/design/p/47e0cba6-fcc4-4336-a601-efe4b49abe11?file=Swift+Registry.dc.html)는 2026-12-14에 종료된다. 디자인 23개 앱 화면 중 약 11개만 구현됐다(analytics, security, settings, dashPackages, pkgManage, sso, webhooks, notifications, account, certDetail 미구현). 원본을 먼저 보존하고 대조한다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 우선순위 | 원본 보존을 가장 먼저(내부 마감 2026-11-20) | 결정 완료 |
| 도구 | Playwright MCP, 사용자 로그인 | 결정 완료 |
| Claude Design 프롬프트 | Opus 5.5 low, 모델 변경 확인 창까지 누름 | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- 23화면 목록과 화면별 스크린샷, 원본 HTML·에셋을 저장소 `.design-reference/`에 보존하고 다시 열어 확인
- 화면별 구현 상태 대조표
- 누락 화면 시안 확정

## 범위 밖

- 디자인 자체 변경
- Claude Design 이전(Artifacts) 작업
