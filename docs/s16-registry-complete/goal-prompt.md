swiftregistry-io s16을 끝낸다: Registry 명세(Registry.md·SE-0536)의 서버 기능을 MAY까지 구현한다. 정본: AGENTS.md, docs/s16-registry-complete/plan.md(결정 D1~D7, F1~F5·F7·F8), 이슈 #556~#562. 결정은 임의로 바꾸지 않는다. 명세 원문 사본은 .agent/registry-se/.

규칙
- 원장: .agent/s16/ledger.md(gitignore 확인). F마다 상태(진행/외부 대기/사용자 대기/차단/완료), 증거, SHA, 사용량(openusage claude·codex 시작·F 종료·최종).
- 순서: F0(plan·goal-prompt 커밋) → F1 → F2 → F3 → F4 → F5 → F7 → F8. develop에서 feature/s16-* 분기, develop에 직접 머지, PR·워크트리 금지. 머지 전 fetch와 SHA 기록, 끝난 브랜치는 삭제하고 SHA 원장 기록.
- F 착수 전 도구를 AskUserQuestion으로 협상. 코드 수정은 /codex:rescue, 빌드·테스트·git 원격은 Claude 직접. 위임 결과는 git diff와 재실행으로 판정.
- 코드 변경 후 graphify update ., CHANGELOG, contracts/openapi 갱신과 gen:api. 결제·해지 문구는 건드리지 않는다.
- 서버 검증은 Linux swift:6.1 컨테이너(openssl·python3 설치)와 일회용 postgres:16, RUN_DB_INTEGRATION_TESTS=1. pnpm은 npx -y pnpm@9.15.4. swiftformat은 0.62.1.
- F3 착수 전 운영 DB의 pg_trgm 설치 권한을 읽기 전용으로 확인한다. 없으면 F3를 사용자 대기로 기록하고 나머지를 진행한다.
- 새 테스트는 운영 코드를 백업 후 일부러 틀리게 바꿔 실패를 확인하고, 복원 뒤 cmp로 원복을 확인한다. timeout 증가·skip·단언 완화 금지. 같은 원인 실패 2회면 멈추고 보고.
- develop→main 승급, 태그, 운영 배포는 이 goal 범위가 아니다. 모든 F가 develop에 머지되면 AskUserQuestion으로 승급 여부만 묻는다.
- 시크릿은 출력·커밋 금지.

완료 조건(확인 명령, 증거 위치)
1. F1(#556): 게시 metadata 스키마 위반 422, 추가 필드 보존, 4.2 응답 metadata 반환, 서명 경로 일치를 Linux DB 테스트로 실행≥1·실패0·skip0. 무력화 실패 테스트 이름과 cmp 원장.
2. F2(#557): GET /availability 200·Content-Version 1·capabilities JSON 테스트.
3. F3(#558): 검색 파서 단위 테스트와 DB 테스트(results·identity 중복 금지·고유 total, 권한 필터, fuzzy는 자유어·name·description만, scope·author 부분 일치, pkg purl, 결정적 정렬·페이지 경계, 악성 입력·상한 초과 400, 429), 1만 패키지·10만 버전 시드의 EXPLAIN과 p95 원장, availability에 search capability.
4. F4(#559): Basic(토큰) 게시 성공, 계정 비밀번호 거부, WWW-Authenticate 테스트.
5. F5(#560): 동기 기본 유지, 비동기 202·상태 URL 202/301/4xx(동기와 동일 오류), DELETE 취소 전·후, 중복 409, 큐 상한 503, worker 재시작 재개 테스트.
6. F7(#561): 목록 canonical·alternate Link 테스트.
7. F8(#562): docs 안내(set→login→metadata→publish→search→.package(id:)→resolve)를 로컬 compose에서 SwiftPM CLI로 그대로 실행한 로그. search CLI가 없는 툴체인이면 curl로 대체하고 그 사실을 기록.
8. 최종 develop SHA에서 AGENTS.md 4절 전체(서버·웹 lint/test/build/e2e/gen:api diff·MCP·scripts) 실패0, 실행·skip 수 기록, develop push CI ci-success.
9. 수용 기준을 증거로 충족한 이슈만 닫고 #1에 s16 결과 코멘트. git branch -a가 main·develop뿐.

예외와 종료
- AskUserQuestion으로 사용자가 명시적으로 면제하거나 범위에서 제외해 원장에 기록한 항목은 완료 조건의 예외로 보고, 차단으로 결정된 항목은 미충족으로 보고한 뒤 종료할 수 있다. 종료와 완료는 구분한다.
- 사용자 대기: pg_trgm 권한 부재, SE-0536 포함 툴체인 부재, main 승급 결정.
- 외부 원인으로 못 한 필수 단계는 차단으로 기록한다. Stop 훅이 같은 사유로 막으면 반복하지 말고 /goal clear나 범위 결정을 AskUserQuestion으로 묻는다.
- 종료 직전 최종 답변에 완료 조건마다 그 턴에 다시 실행한 확인 명령 출력(종료 코드, SHA, 이슈 번호), Cron·백그라운드 작업 0개, 삭제 브랜치 SHA, 단계별 도구 표, 사용량 증가분(추정)을 직접 적는다.
