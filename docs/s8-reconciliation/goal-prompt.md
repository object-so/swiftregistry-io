**이력 문서.** 아래 프롬프트의 위임은 종료됐다. 현재 작업에는 [현재 공용 러너 정책 D29](../../intent/org-transfer-and-backlog/spec.md#실행-결정과-위임-이력)를 적용한다.

Swift Registry의 열린 이슈를 docs/s0-signup-lockdown → s1-design-parity → s2-mail → s3-legal → s4-billing → s5-dashboard → s6-sso → s7-enterprise → s8-reconciliation 순서로 해소한다. 먼저 AGENTS.md, CLAUDE.md, 이슈 #1을 읽고 각 plan.md의 "다음 한 단계"부터 시작한다. 결정의 정본은 각 intent.md "사용자 결정" 표와 이슈 본문의 "2026-11-03 결정과 담당 feature" 섹션이다. 의존성 표는 s8-reconciliation 문서에 있고, 선행이 막히면 독립 feature를 진행한다.

첫 커밋(s0 feature 브랜치)에 작업 트리의 docs/s*, r4·r6 plan 갱신, AGENTS.md, CLAUDE.md 변경을 넣는다. .gitattributes, .serena/project.yml, .playwright-mcp/는 스테이지하지 않는다. 브랜치는 feature/* → develop → main, PR 없음, 워크트리 금지. 코드 리뷰 게이트만 생략하고 AGENTS.md 6절 승급 조건(사용자 확인, develop push ci-success, 필수 job success, 원격 SHA 재확인, fast-forward)은 지킨다. 태그와 배포는 그 SHA의 main push ci-success 뒤에 한다.

위임: s0의 운영 DB 백업 확인 뒤 gmail.com 22계정 삭제와 SIGNUP_ENABLED=false 배포. SES 도메인 인증, DKIM DNS 레코드 추가, 발송 전용 IAM 사용자 생성, 샌드박스 해제 요청(비용 승인됨). Toss 테스트 키(~/.config/swiftregistry/secrets/toss-test-{sk,security}) 사용. 레지스트리 CA 키 생성과 운영 secret 배치. 법무 초안 작성(비공개).

금지: 위 계정 외 운영 데이터, 백업, 감사 로그, 개인키 삭제. 강제 push, macmini, GitHub 호스팅 러너, 미병합 브랜치 삭제. SES 외 비용, 위 외 DNS·IAM 변경. 법무 문구 공개, 라이브 결제 활성화, Toss 라이브 키 사용. 비밀값 출력(파일로 전달).

Claude Design(Playwright, 사용자 로그인)에 프롬프트를 보낼 때는 Opus 5.5 low로 바꾸고 확인 창까지 누른다. s1 원본 보존은 2026-11-20까지 끝낸다.

완료 조건과 확인 방법:
1. 운영 users에 gmail.com 0건, 가입 API 차단, 스모크 실패 0: psql count, deploy-prod.sh smoke, #544 코멘트.
2. .design-reference/에 23화면 스크린샷과 원본이 있고 다시 열림, 대조표가 #319에 있음: ls, 이슈 코멘트.
3. #545~#552와 기존 이슈의 입력 불필요 범위가 develop에 구현되고 각 spec.md 필수 시나리오 테스트가 존재: gh issue view, 테스트 이름 목록을 각 plan.md에 기록.
4. 최종 승급 SHA에서 AGENTS.md 4절 전체 세트 실행 수 1 이상, 실패 0, skip 사유 기록. 웹 화면은 다크 1280×900, 라이트 390×844 스크린샷을 직접 열어 확인.
5. 사용자 확인 후 main 승급, 태그, 배포, 스모크 실패 0: gh release view, lilith secrets/.deployment.
6. 각 plan.md 체크리스트와 #1 최종 대조(Dependabot, 미릴리스 변경, 소유 자원)가 최신.

완료 조건 예외(사용자 대기, 원장에 기록하면 종료 가능): s3 법무 공개 승인, s4 빌링 계약과 운영 결제 활성화, 가입 재개 결정. SES 샌드박스 해제는 외부 대기로 주 1회 확인한다.

규칙: 합성 fixture 결과를 운영 증거로 세지 않는다. CI 대기는 30분 뒤 진단, 추가 30분 뒤 독립 작업. 같은 원인 2회면 재시도를 멈추고 조사한다. Stop 훅이 같은 사유로 막으면 한 번 보고하고 /goal clear나 범위 결정을 묻는다. 사용자 중단 지시가 goal보다 우선한다. 진행은 #1과 각 plan.md에 기록한다. 보고는 한국어로 한다.
