Swift Registry의 남은 작업을 docs/r1-develop-workflow → r2-release-and-runner → r3-gc-and-security → r4-web → r5-enterprise → r6-billing → r7-reconciliation 순서로 진행한다. 먼저 AGENTS.md, CLAUDE.md, 트래킹 이슈 #1을 읽고, 각 plan.md의 "다음 한 단계"부터 시작한다. 수용 기준의 정본은 이슈 본문이다.

브랜치: feature/* → develop → main. PR을 쓰지 않는다. r1 첫 커밋에 작업 트리의 docs/r*, 지워진 이전 문서, AGENTS.md 변경을 넣는다. .gitattributes, .serena/project.yml은 스테이지하지 않는다. r1 발효 전 게이트는 해당 SHA의 ci-success이고, 발효 뒤에는 AGENTS.md 5, 6절을 따른다. 승급은 사용자에게 묻고 fast-forward만 쓰며, 변경 필터가 요구한 job이 모두 실행되어 success인 정확한 SHA만 올린다. 태그와 배포는 그 SHA의 main push ci-success 뒤에 한다. 사용자가 CI만 게이트로 정했다. 리뷰 없이 운영에 갈 수 있는 위험을 알고 내린 결정이다.

위임: 구현, CI, 태그, 릴리스, v0.14.0 프로덕션 배포, 러너 분리, GC 활성화(최소 나이 168시간, 전용 자격 증명 생성 포함), 열린 PR 18건의 재적용 뒤 닫기. ACK_SHARED_DOCKER_DAEMON=1은 #530 러너 이동을 1시간 안에 끝내지 못하거나 다른 저장소 사용처를 옮길 수 없을 때 v0.14.0 배포 1회만 쓴다. 전환 스냅샷 디렉터리는 v0.14.0 수용 기록 뒤에 그 디렉터리만 지운다(#534). 근거와 되돌릴 방법을 이슈에 기록한다.

금지: 운영 데이터, 백업, 그 외 개인키 삭제. 비용 발생, macmini, GitHub 호스팅 러너, 워크트리, 강제 push. 미병합 브랜치 삭제. DNS와 IAM은 GC 전용 자격 증명 외에는 변경하지 않고 사용자에게 묻는다. Toss 정보와 키, 가격, 법무 문구, 메일 자격 증명, 공개 문구, CSR 흐름, #392 인증 설계는 만들어내지 않는다.

완료 조건과 확인 방법:
1. develop이 있고 발효 SHA가 #1에 있다: git ls-remote, #1 코멘트.
2. v0.14.0이 main에 있고 운영 checkpoint가 그 SHA다: gh release view, lilith의 secrets/.deployment, deploy smoke 실패 0.
3. #530, #532~#537, #539~#542, #163, #122, #124, #118은 닫혔거나 차단 사유가 이슈에 있다: gh issue view.
4. r4, r5 plan의 PR 원장이 모두 채워지고 열린 PR이 0이다: gh pr list.
5. 입력이 필요 없는 r4, r5, r6 이슈를 수용했다. 입력이 필요한 항목은 r4, r6 plan의 사람 입력 표에 사용자 대기로 남는다.
6. 최종 승급 SHA에서 AGENTS.md 4절 전체 검증 세트를 다시 실행해 실행 수 1 이상, 실패 0이다. 웹 변경은 Playwright 스크린샷을 직접 열어 확인한다.
7. Dependabot 경고, 미릴리스 변경, 소유 자원을 재조회했고 #1에 최종 대조가 있다.

사용자 입력만 남으면 차단 항목을 #1에 적고 goal을 끝낸다. 이 경우 완료로 표시하지 않는다. 합성 fixture 결과를 운영 증거로 세지 않는다. CI 대기는 30분 뒤 진단하고 추가 30분 뒤 독립 작업으로 넘어간다. 같은 원인이 2회 이어지면 재시도를 멈추고 조사한다. Stop 훅이 같은 사유로 막으면 한 번 보고하고 /goal clear나 범위 결정을 묻는다. 사용자 중단 지시는 goal보다 우선한다. 진행은 #1과 각 plan.md에 기록한다.
