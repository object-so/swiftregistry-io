# s10~s14 대조와 정리: spec

작업 방식, 승급 조건, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다.

## 지침과 문서

- AGENTS.md 2절과 CLAUDE.md의 현재 순서를 s10~s14로 함께 고친다. 미병합 브랜치 예외 문장을 두 파일에 함께 넣는다.
- `docs/s0-signup-lockdown/plan.md`, `docs/s2-mail/plan.md`의 낡은 진행 기록을 실제 머지와 배포 근거로 정정한다.

## 이슈

- #104: 닫힌 하위 이슈(#105, #108, #109) 체크.
- #125: 수용 기준마다 증거(SHA, 실측)를 대조해 미충족이 없을 때만 닫는다(AGENTS.md 이슈 종료 규칙).
- #1: 본문의 낡은 PR 표를 현재 상태로 바꾸고 7개 완료 항목별 대조표를 코멘트로 남긴다. #1은 사용자 대기 항목이 남는 동안 닫지 않는다.
- 이슈는 수용 기준이 증거와 함께 충족된 경우에만 닫는다.

## 브랜치

- 삭제 전 `git worktree list`, 하위 브랜치 여부를 확인한다.
- 머지 확인: `git branch --merged develop`.
- 대체 확인: 미머지 브랜치마다 `git cherry develop <branch>`의 `+` 커밋을 patch-id로 develop과 대조하고, 남으면 내용 대조(`git diff develop...<branch> --stat`)로 r4 재적용 여부를 확인한다.
- 원장에 `브랜치 | SHA | 근거`를 적은 뒤 로컬(`git branch -D`)과 원격(`git push origin --delete`)을 각각 단독 명령으로 지운다. dependabot 등 다른 주체의 원격 브랜치는 건드리지 않는다.

## 검증 명령

- `git branch -a`, `gh issue list --state open`, 원장의 삭제 SHA 목록
