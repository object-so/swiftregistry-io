# docs — 제품 · 개발 문서 소스

Swift Registry의 제품 문서와 개발 문서의 소스를 두는 곳입니다. 아키텍처 설명, 운영 런북, 의사결정 기록(ADR), 사용자 가이드 등 산문 위주 문서가 여기에 모입니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 디렉터리는 아직 비어 있습니다. 문서는 각 기능이 구현되는 페이즈에 맞춰 점진적으로 추가됩니다.

저장소 루트에는 이미 다음 운영 문서가 있습니다(이 디렉터리와 별개): `README.md`, `AGENTS.md`(자율 개발 런북), `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`. 제품 명세와 로드맵의 정본은 코드가 아니라 **GitHub Issues/Milestones**(고정된 "Roadmap & Tracking" epic)에 있습니다.

## web `/docs`와의 관계

이 디렉터리는 **문서 소스(source)** 이고, 사용자 대면 렌더링은 `web`이 담당합니다.

```mermaid
flowchart LR
    Docs["docs/ (Markdown 소스)"] -->|렌더링/번역| Web["web /docs<br/>(swiftregistry.io)"]
```

- `docs/`는 다국어 이전의 원본 산문과 다이어그램을 보관합니다.
- 공개 사이트(`swiftregistry.io`)의 `/docs` 라우트는 이 소스를 i18n(`ko`/`en`/`ja`)으로 렌더링합니다(Phase 6 전후).
- 소스 위치와 렌더링 파이프라인의 정확한 형태는 web 구현(Phase 6)에서 확정합니다. 그 전까지 이 디렉터리는 내부 개발 문서(아키텍처/운영/결정 기록)를 우선 담습니다.

## 작성 스타일(루트 가이드 준수)

- 모든 산문은 **한국어**(정중한 기술 문체, '합니다체')로 작성합니다.
- 코드·식별자·명령어·파일 경로·URL·라벨·Conventional-Commit 키워드는 영문 원형을 유지합니다.
- 이해를 돕는 곳에는 **Mermaid** 코드블록(```mermaid)을 사용합니다.
- 표·코드블록·링크 구조를 보존하고, 과장·이모지 없이 사실 위주로 명료하게 씁니다.

## 개발 메모

- 문서만 변경하는 PR도 동일한 워크플로우를 따릅니다(브랜치 `docs/p<N>-<slug>`, Conventional Commit `docs(...)`, CI `ci-success`).
- 결정 사항·블로커는 채팅이 아니라 관련 GitHub Issue에 기록합니다(`AGENTS.md` 원칙).
