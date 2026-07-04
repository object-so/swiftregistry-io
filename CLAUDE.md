# CLAUDE.md

**정본 런북은 [`AGENTS.md`](./AGENTS.md)입니다. 먼저 이 문서를 읽으세요.** 그다음 핀 고정된
GitHub 트래킹 이슈(`type:epic`, "Roadmap & Tracking")와 현재 페이즈 마일스톤을 엽니다. 이
파일은 Claude Code 전용 메모만 덧붙입니다.

## 작업 방식 (요약 — 전체 내용은 AGENTS.md)
- **Swift Registry**(SwiftPM 레지스트리 + 엔터프라이즈 공급망 플랫폼)를 여러 세션에 걸쳐
  자율적으로 구축합니다. 영속 상태는 채팅이 아니라 **GitHub Issues / Milestones / PRs /
  Releases**에 둡니다.
- **GitHub Flow** + **Conventional Commits** + **머지 커밋** PR. 모든 PR에는 자동으로
  **Codex** 적대적 리뷰가 달립니다(폴링 → 반영 → 머지). **CodeRabbit은 무시합니다.** CI
  `ci-success`는 반드시 통과해야 합니다. **완전 자율**: 수동 승인을 기다리지 않고 머지·릴리스합니다.
- **진행 원장** — 세션 포인터는 `.agents/progress.md`(git-ignored)에 기록·갱신합니다. 새 세션
  재개 시 AGENTS.md·트래킹 이슈(현재 상태 섹션)와 함께 **가장 먼저** 읽으세요(AGENTS.md
  "중단 시 재개" 0단계). Codex clean 판정은 formal review가 아니라 **PR 이슈 코멘트**
  ("Didn't find any major issues" + Reviewed commit==head)로 올 수 있으니 코멘트 채널을
  `--paginate`로 반드시 확인하세요.

## 이 저장소에서 사용 가능한 도구
- **Serena** — 심볼 기반 코드 도구이며 지원 언어는 `swift`, `typescript`입니다
  (`.serena/project.yml`). 코드가 생긴 뒤에는 grep보다 `find_symbol` /
  `find_referencing_symbols`를 우선 사용하세요.
- **CodeGraph** — 소스가 존재한 뒤 `codegraph init -i`를 실행하고, 구조적 질의
  (callers/callees/impact)에 사용하세요. 재인덱싱은 자동이 아니므로 staleness 배너에
  유의하세요.
- **Graphify** — `graphify-out/`에 저장되는 저장소 지식 그래프이며, `/graphify query "..."`로
  질의합니다.
- **direnv** — `cp .env.example .env && direnv allow`.

## 가드레일
- 시크릿, 인증서/키, `.env`, 그리고 로컬 도구·핸드오프 디렉터리(`.codegraph/`,
  `graphify-out/`, `.design-reference/`)는 절대 커밋하지 마세요.
- 본 제품은 보안 제품입니다. 시크릿을 로그에 남기지 말고, 아티팩트는 불변(immutable)으로
  유지하며, 모든 입력을 검증하세요. `SECURITY.md`를 참고하세요.
- 사용자에게는 한국어로 응답하세요(사용자의 전역 선호). 코드/식별자는 영문으로 유지하세요.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
