# 디자인 동기화 마감: spec

수용 기준의 정본은 #223 본문과 #319 대조표다. 작업 방식과 승급 조건은 [AGENTS.md](../../AGENTS.md)를 따른다.

## 필수 시나리오

- Claude Design 접속은 Playwright MCP로 한다. 전송 전 모델은 Opus 5.5 Low로 맞추고 `Change effort` 확인 창까지 누른다(CLAUDE.md).
- 원본은 Share → Export → `Project HTML` → `Project archive`로 받는다. `Standalone HTML`은 사용량을 쓰므로 쓰지 않는다.
- 받은 파일은 도구가 돌려준 경로에서 `design/claude-design/<날짜>/`로 복사하고 크기와 sha256을 원장에 적는다.
- 체크리스트 항목마다 같은 기기·해상도·모드로 시안과 구현을 캡처하고 파일을 직접 열어 확인한다.
- 생성기가 지어낸 수치·문구는 받지 않는다. 시안 산문과 코드가 다르면 코드를 따른다.

## 검증 명령

- `pnpm --dir web run lint`, `pnpm --dir web run build`
- 최종 SHA에서 web unit, e2e(AGENTS.md 4절 세트)

## 범위 밖

새 시안 생성, 프로젝트 삭제, 공유 설정 변경, 결제.
