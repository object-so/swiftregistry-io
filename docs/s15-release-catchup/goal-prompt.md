swiftregistry-io s15를 끝낸다: Toss 심사 가능 상태와 v0.17.0 운영 배포. 정본: AGENTS.md, docs/s15-release-catchup/{intent,spec,plan}.md(결정 D1~D15), 이슈 본문. 결정은 임의로 바꾸지 않는다.

규칙
- 원장: .agent/s15/ledger.md(gitignore 확인). feature마다 상태(진행/외부 대기/사용자 대기/차단/완료), 증거, SHA, 사용량(openusage claude·codex).
- 순서: plan.md F0→F8. develop에서 feature/s15-*를 분기해 develop에 직접 머지, PR 없음, 워크트리 금지. 머지 전 fetch와 SHA 기록.
- feature 착수 전 도구를 AskUserQuestion으로 협상. 코드 수정 위임은 /codex:rescue, 빌드·테스트·git 원격은 Claude 직접, 결과는 git diff와 재실행으로 판정.
- 코드 변경 후 graphify update . 실행, CHANGELOG 기록. 결제·해지 문구 변경 시 refund.ko.md 함께.
- pnpm은 npx -y pnpm@9.15.4. 서버는 Linux swift:6.1(docker volume 또는 CI). DB 통합 테스트는 일회용 DB만.
- 시크릿 값과 심사 계정 비밀번호는 출력·로그·캡처·커밋 금지. toss-test-ck가 없으면 D12 값으로 0600 파일 생성.
- 결제는 테스트 키만(BILLING_ALLOW_LIVE 금지). SIGNUP_ENABLED=false 유지. 배포 전 별도 백업 없음(D3).
- 위임(D9): 최종 SHA 1건에 한해 AGENTS.md 6절 검사 통과 시 질문 없이 main fast-forward, v0.17.0 태그, 운영 배포. 실패 시 멈추고 AskUserQuestion. 배포 controller의 자동 롤백은 코드만 되돌리며 암호화 마이그레이션 뒤 구버전은 빌링키를 못 읽는다(spec F3).

완료 조건(확인 명령, 증거 위치)
1. F1: 같은 SHA의 main push CI에서 web job 성공(gh run view), OnboardingFlow 해당 테스트 ms 원장.
2. F2: 운영 curl로 /ko|en|ja/legal/{terms,privacy,refund} 9건 200과 각 로케일 본문, pricing 3로케일 200·9,900원(VAT 포함) 표기, 390 폭 footer·pricing 캡처를 직접 연 기록.
3. F3·F4: spec 시나리오 서버 테스트가 Linux에서 실행≥1·실패0·skip0, 일회용 DB 마이그레이션 테스트(평문→v1, 재실행, 키 누락 기동 실패), 무력화 검사 실패 테스트 이름과 cmp 원복, gen:api 생성물 diff 0.
4. F5: docker compose -f docker-compose.prod.yml config 성공, scripts/tests unittest 실패0, Version.swift 0.17.0.
5. F6: 로컬 운영 compose에서 테스트 키 checkout→첫 결제→내역→해지 로그(시크릿 제거)·캡처.
6. F7: main push ci-success(v0.17.0 SHA), release.yml 성공, curl https://registry.swiftregistry.io/healthz 가 0.17.0, 심사 계정으로 운영 테스트 결제 1건·해지 성공, 웹훅 수신 로그, review-guide.md, 마지막 자동 백업 시각 원장.
7. F8: #124·#125·#223·#237 수용 기준 대조 코멘트 URL, 외부 대기 재개 조건 표(plan.md).
8. 이슈 #553 #454 #106 #107 #554 #555 #110 #283 #451은 수용 기준이 증거로 충족될 때만 닫고, #1에 s15 결과 코멘트. git branch -a가 main·develop뿐(삭제 브랜치 SHA 원장).
9. 최종 SHA에서 AGENTS.md 4절 전체(서버·웹 lint/test/build/e2e/gen:api·MCP·scripts) 실패0, 실행·skip 수 기록.

예외와 종료
- 사용자 대기(완료 조건 예외): live 키·계약, 가입 재개, SAML 실제 IdP, Linux kind, #124 게이트웨이 40·41행, #125 Compose 실호스트. 웹훅을 사용자가 아직 등록하지 않았으면 운영 수신 확인만 사용자 대기로 분리.
- AskUserQuestion으로 사용자가 명시적으로 면제하거나 범위에서 제외해 원장에 기록한 항목은 완료 조건의 예외로 보고, 차단으로 결정된 항목은 미충족으로 보고한 뒤 종료할 수 있다. 종료와 완료는 구분한다.
- 외부 원인으로 못 한 필수 단계는 차단으로 기록. 같은 원인 실패 2회면 멈추고 보고. timeout 증가·skip·단언 완화 금지.
- 종료 직전 최종 답변에 완료 조건마다 그 턴에 다시 실행한 확인 명령 출력(종료 코드, SHA, 이슈 번호), 이 세션이 만든 Cron·백그라운드 작업 0개 확인, 삭제 브랜치 SHA, 단계별 사용 도구 표, 사용량 증가분(추정)을 직접 적는다.
