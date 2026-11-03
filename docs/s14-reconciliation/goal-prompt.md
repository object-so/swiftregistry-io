swiftregistry-io의 s10~s14를 끝낸다. 정본: AGENTS.md, docs/s14-reconciliation/plan.md(순서·대기 표), 각 docs/s1{0..4}-*/{intent,spec,plan}.md, 이슈 본문. 결정은 각 intent.md 표(2026-11-04)가 정본이며 임의로 바꾸지 않는다.

규칙
- 원장: .agent/s10-s14/ledger.md(gitignore 확인). feature마다 상태(진행/외부 대기/사용자 대기/차단/완료), 증거, SHA, 사용량(openusage claude·codex) 기록.
- 브랜치: develop에서 feature/s1x-*를 분기해 작업 후 develop에 직접 머지. PR 없음. 머지 전 develop push ci-success와 원격 SHA 재조회(AGENTS.md 6절). 워크트리 금지.
- 각 feature 착수 전에 사용할 도구를 AskUserQuestion으로 협상한다. feature 단계는 빌드·컴파일 확인, 전체 테스트는 승급 전 최종 SHA에서.
- 코드 변경 후 graphify update . 실행. CHANGELOG에 작업 단위 기록. 작업 끝마다 인사이트 후보를 AskUserQuestion으로 제시하고 승인분만 AGENTS.md·CLAUDE.md·메모리에 반영.
- 코드 수정 위임은 /codex:rescue, 빌드·테스트·git 원격은 Claude 직접. 위임 결과는 git diff와 직접 재실행으로 판정.
- 결제는 테스트 키(~/.config/swiftregistry/secrets/toss-test-*)와 FakeToss만. live 키, BILLING_ENABLED 운영 전환, LEGAL_PUBLISHED, SIGNUP_ENABLED 변경 금지.
- Claude Design은 Playwright MCP, Opus 5.5 Low와 확인 창까지. 내보내기는 사용자 허락 후, 기한 2026-11-20.

순서: s10 1단계 → s11 → s12 → s13 → s10 2단계 → s14 → develop→main 승급 질문.

완료 조건(각각 확인 명령과 증거 위치)
1. s10: design/claude-design/<날짜>/ archive 존재와 sha256(shasum -a 256 출력), 체크리스트 항목별 시안·구현 캡처 경로가 원장에 있음.
2. s11: grep -rn "확인 필요" web/content/legal 0건, 수탁사·리전 실측표가 원장에 있음.
3. s12: docs/s12-billing-renewal/spec.md 필수 시나리오 테스트가 Linux swift:6.1(docker volume)에서 통과(실행 수≥1, skip 0), swiftformat 0.62.1 lint 0건, 무력화 검사 2건의 실패 테스트 이름과 cmp 원복 기록.
4. s13: GET /api/orgs/:id/billing/payments 서버 테스트(owner·member·503), web unit(정상·빈 값·오류·503), 1280×900 다크·390 라이트 캡처를 직접 연 기록.
5. s14: AGENTS.md·CLAUDE.md 정정 커밋 SHA, #104 체크, #125 대조 결과, #1 대조 코멘트 URL, git branch -a 결과가 main·develop뿐(예외는 원장에 사유), 삭제 브랜치 SHA 목록.
6. 모든 feature가 develop에 머지되고 git log origin/develop에 포함됨(SHA). develop→main 승급은 AskUserQuestion으로 묻고, 승급하면 AGENTS.md 4절 전체 세트(Linux XCTest, Swift Testing, swiftformat, web lint/build/unit/e2e/gen:api, MCP, scripts)를 최종 SHA에서 실행해 실패 0, 실행·skip 수를 기록.

예외와 종료
- 사용자 대기(완료 조건 예외): 법무 공개·en/ja 번역, 토스 계약·live 키·콘솔 웹훅(#107 #110 #451), 가입 재개, SAML 실제 IdP, Linux kind, #124 게이트웨이, SES 운영 수신, 대시보드 mockMetrics(#222 계열).
- AskUserQuestion으로 사용자가 명시적으로 면제하거나 범위에서 제외해 원장에 기록한 항목은 완료 조건의 예외로 보고, 차단으로 결정된 항목은 미충족으로 보고한 뒤 종료할 수 있다. 종료와 완료는 구분해 보고한다.
- 외부 원인으로 못 한 필수 단계는 차단으로 기록하고 장애 보고로 완료를 대신하지 않는다. 같은 원인 실패 2회면 멈추고 보고.
- 이슈는 수용 기준이 증거로 충족될 때만 닫는다. #1은 사용자 대기가 남으면 열어 둔다.
- 종료 직전 최종 답변에 완료 조건마다 그 턴에 다시 실행한 확인 명령의 출력(종료 코드, SHA, 이슈 번호)을 직접 적는다. 이 세션이 만든 Cron·백그라운드 작업 0개 확인, 삭제 브랜치 SHA, 단계별 사용 도구 표, 사용량 증가분(추정)을 함께 적는다.
