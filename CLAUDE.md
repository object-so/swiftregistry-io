# CLAUDE.md

정본은 [AGENTS.md](./AGENTS.md)다. 먼저 해당 런북, 활성 `intent/` 명세·계획과 GitHub 트래킹 이슈 #1을 읽는다.
모델·goal 선등록·자율 판단·검증·머지·러너·자원 회수는 정본을 따른다. 사용자에게는 한국어로 보고한다.
CI·릴리스는 `runs-on.group: Default`와 job별 Linux 라벨을 함께 지정해 기존 `object-so` 조직 공용 러너에서 실행한다.
에이전트의 공용 러너 관리 범위는 [AGENTS.md의 읽기 전용 지침](./AGENTS.md#ci--조직-공용-자체-러너만-사용)을 따른다.
Claude 전용 도구가 없으면 존재한다고 가정하지 않고 사용 가능한 동등 경로로 진행한다.
현재 작업 순서는 `docs/s17-closeout/plan.md`의 0~6단계다(2026-12-17, AGENTS.md 2절). 대체가 확인된 미병합 브랜치만 SHA 기록 후 삭제할 수 있다.
Claude Design 원본(`design/claude-design/`)은 커밋하지 않고 sha256만 원장에 남긴다(#223).
결제·해지 동작을 바꾸면 `web/content/legal/refund.ko.md` 문구도 같은 작업에서 맞춘다.
예약 job의 외부 호출은 `run`(한 트랜잭션)이 아니라 커밋 뒤 `afterRun`에서 별도 트랜잭션으로 한다.
웹에 표를 추가하면 390 폭 캡처를 직접 열어 열 간격을 확인한다.
디자인 대조에서 시안의 예시 수치·기능 차이는 결함이 아니고, 레이아웃 파손만 결함으로 본다.
Codex 위임 결과의 "GitHub 근거 없음"은 Claude가 이슈 코멘트를 직접 읽어 다시 판정한다.
Claude Design(Playwright로 조작)에 프롬프트를 보낼 때는 Opus 5.5 low로 바꾸고 브라우저 안의 확인 창까지 눌러야 적용된다.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. When the answer is under a Markdown heading, `graphify section "<heading>"` prints that section's text, so the .md need not be opened. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.
