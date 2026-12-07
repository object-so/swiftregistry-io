# agent-skills — 에이전트 스킬 팩 (6종)

AI 에이전트(Claude 등)가 Swift Registry를 다루는 실무 시나리오를 표준 절차로 묶은 Markdown 스킬 팩 모음입니다. 각 스킬은 특정 작업 흐름(Xcode 설정, 마이그레이션, JFrog 연동, 서명, CI 진단, no-GitHub 빌드 검증)을 단계별로 안내합니다.

## 현재 상태

6개 스킬의 `SKILL.md` 가 실제 CLI(`swiftregistry`)의 명령·옵션과 MCP 도구에 맞춰 작성되어 있습니다. CLI 에 없는 기능(예: 매니페스트의 `url` → `id` 자동 변환, CSR 생성과 서명, JFrog 동기화)은 각 스킬이 «없다»고 적고 대신할 방법을 안내합니다.

## 6개 스킬

| 디렉터리 | 용도 |
|---|---|
| `swiftregistry-xcode-setup` | Xcode 워크스페이스/프로젝트에 레지스트리를 연결하는 설정. `xcworkspace`/`xcodeproj`/`Package.swift` 자동 감지 후 SwiftPM 레지스트리 구성 |
| `swiftregistry-registry-migration` | 기존 Git 의존성을 레지스트리로 이전(미러 매핑 또는 매니페스트 수정), 충돌 해소 |
| `swiftregistry-enterprise-jfrog` | JFrog Artifactory Swift 저장소 연결(도달 가능성·토큰 점검, 설정 병합) |
| `swiftregistry-signing-certificates` | 패키지 서명 인증서의 진단과 신뢰 루트(trust-root) 설치 |
| `swiftregistry-ci-diagnostics` | CI 설정 스니펫 생성과 CI 빌드 실패 진단 |
| `swiftregistry-no-github-required` | GitHub 직접 접근 없이 빌드가 동작하는지 검증(공개 호스트 차단, 레지스트리 미스 시 실패 처리) |

## 스킬과 MCP 도구

| 스킬 | 쓰는 CLI 명령 | 대응하는 MCP 도구 |
|---|---|---|
| `swiftregistry-xcode-setup` | `setup`, `login`, `doctor`, `resolve-test` | `setup-instructions`, `generate-registries`, `generate-mirrors` |
| `swiftregistry-registry-migration` | `analyze`, `mirror add`·`import`·`doctor`, `resolve-test` | `analyze-graph`, `generate-mirrors`, `package-info` |
| `swiftregistry-enterprise-jfrog` | `jfrog test-auth`·`generate-config`, `doctor --check-connection` | (전용 도구 없음) |
| `swiftregistry-signing-certificates` | `signing doctor`, `trust install`, `signing evidence` | `signing-doctor`, `package-info` |
| `swiftregistry-ci-diagnostics` | `ci generate`, `doctor`, `analyze`, `resolve-test` | `ci-snippet`, `analyze-graph`, `no-github-check` |
| `swiftregistry-no-github-required` | `mirror check`·`add`·`doctor`, `resolve-test` | `no-github-check`, `generate-mirrors`, `import-request`(미러 프로필 생성, 조직 `mirror:admin` 필요) |

서명 진단·설치와 SwiftPM 소비 설정은 같은 디렉터리를 참조하도록 구성합니다. [CI 문서의 서명 설정](../docs/ci-integration.md#서명)을 참고합니다.

## 설치와 확인

이용하는 에이전트가 안내하는 프로젝트 스킬 디렉터리에 필요한 스킬 폴더를 복사합니다. 복사 뒤에는 실행 중인 에이전트에서 스킬 이름과 설명을 확인합니다. 스킬을 추가해도 CLI·MCP·토큰은 설치되지 않습니다. CLI는 `swiftregistry --version`과 해당 하위 명령의 `--help`로 확인하고 MCP는 [stdio 연결 안내](../mcp/README.md)를 따릅니다. MCP의 `package-info`는 패키지 ID를 받아 조회합니다. 검색은 Registry `GET /search`, 발행은 지원되는 SwiftPM의 `swift package-registry publish`를 사용합니다.

## 구조

```
agent-skills/
  <스킬 이름>/
    SKILL.md            트리거·입력·절차·MCP 도구·안전 제약·산출물·실패 양상·보고 방법
```

## 개발 메모

스킬은 산문 위주의 Markdown 문서이므로 별도 빌드가 없습니다. 작성 시:

- 트리거 조건과 적용 시나리오를 명확히 기술합니다.
- CLI/mcp 도구의 실제 명령·플래그와 일치시킵니다.
- 명령·식별자·파일 경로·URL은 영문 원형을 유지하고, 산문은 한국어로 작성합니다(루트 문서 스타일 가이드).
