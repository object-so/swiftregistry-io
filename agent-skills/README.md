# agent-skills — 에이전트 스킬 팩 (6종)

AI 에이전트(Claude 등)가 Swift Registry를 다루는 실무 시나리오를 표준 절차로 묶은 Markdown 스킬 팩 모음입니다. 각 스킬은 특정 작업 흐름(Xcode 설정, 마이그레이션, JFrog 연동, 서명, CI 진단, no-GitHub 빌드 검증)을 단계별로 안내합니다.

## 현재 상태

6개 스킬 모두 `SKILL.md` 초안이 있습니다. 각 파일은 스텁(골격만 정의) 상태임을 문서 상단에 명시하며, 명령어·정확한 파일 경로·예시 출력은 **Phase 11**에서 실제 서명 파이프라인·mcp 서버·CLI에 맞춰 채워집니다.

## 6개 스킬

| 디렉터리 | 용도 |
|---|---|
| `swiftregistry-xcode-setup` | Xcode 워크스페이스/프로젝트에 레지스트리를 연결하는 설정. `xcworkspace`/`xcodeproj`/`Package.swift` 자동 감지 후 SwiftPM 레지스트리 구성 |
| `swiftregistry-registry-migration` | 기존 Git 의존성을 레지스트리로 이전. Git → 레지스트리 미러/전환, 충돌 해소 |
| `swiftregistry-enterprise-jfrog` | JFrog Artifactory와의 엔터프라이즈 연동(미러·프록시·자격증명) |
| `swiftregistry-signing-certificates` | 패키지 서명 인증서와 신뢰 루트(trust-root) 설정·검증 |
| `swiftregistry-ci-diagnostics` | CI 빌드 실패 진단. 레지스트리 해석 실패·네트워크·캐시 문제 분석 |
| `swiftregistry-no-github-required` | GitHub 직접 접근 없이 빌드가 동작하는지 검증(공개 호스트 차단, 레지스트리 미스 시 실패 처리) |

각 스킬은 대응하는 백엔드 기능·CLI 명령(`swiftregistry setup`/`doctor`/`analyze` 등)과 mcp 도구를 전제로 합니다.

## 계획된 구조

각 스킬 디렉터리는 표준 스킬 레이아웃을 따릅니다(스킬 정의 + 보조 리소스).

```
agent-skills/
  swiftregistry-xcode-setup/
    SKILL.md            트리거·절차·예시
    ...                 보조 스크립트/템플릿(필요 시)
  swiftregistry-registry-migration/
  swiftregistry-enterprise-jfrog/
  swiftregistry-signing-certificates/
  swiftregistry-ci-diagnostics/
  swiftregistry-no-github-required/
```

## 개발 메모

스킬은 산문 위주의 Markdown 문서이므로 별도 빌드가 없습니다. 작성 시:

- 트리거 조건과 적용 시나리오를 명확히 기술합니다.
- CLI/mcp 도구의 실제 명령·플래그와 일치시킵니다.
- 명령·식별자·파일 경로·URL은 영문 원형을 유지하고, 산문은 한국어로 작성합니다(루트 문서 스타일 가이드).
