# Enterprise 코드 수정 인계 (2026-11-03)

`feature/s7-enterprise`를 유지했다. commit/push·브랜치 변경·빌드·테스트·Docker·kind 실행,
키 파일 접근·의존성 추가·외부 리소스 생성은 하지 않았다. 기존 `.gitattributes`,
`.serena/project.yml`, `.playwright-mcp/` 변경은 보존했다.

## 구현과 남은 경계

- **SMTP 후속 구현:** 최초 인계의 SMTP 미구현 상태는 `feature/s9-security-followups`에서
  기존 전이 패키지의 NIOCore/NIOPosix/NIOSSL 제품을 사용하는 TLS 전용 SMTP 구현과 테스트로 대체했다.
  후속 구현의 빌드·테스트는 실행하지 않았으며 Claude 검증 대기다.
- Compose는 정본 include를 유지하고 추가 override에서 billing을 false로 고정했다.
  SMTP는 설정 전달을 사용하며 STARTTLS/implicit TLS와 인증서·호스트 검증을 강제한다.
- 관리자 CLI는 기존 토큰 저장소·만료·단일 사용·세션 폐기 경로를 재사용한다.
  메일 요청 capability와 관리자 링크 확인 capability를 분리했다.
- kind 스크립트는 합성 DB/토큰/TLS와 별도 kubeconfig·SwiftPM 설정을 사용한다.
  chart pin 이미지는 로컬 Docker에 준비해야 한다. imported manifest digest를 containerd에서 읽어
  시험 전용 reference로 지정한다. API·worker·web Ready, private publish, registry resolve와
  자기 소유 자원 정리의 실제 성공은 아직 확인하지 않았다. Linux용이며 macOS trust 동작도 미검증이다.
- 릴리스 job은 X64 self-hosted runner의 사전 설치 syft/cosign을 사용한다.
  현재 main push ci-success와 정확한 SHA를 확인한 뒤 GHCR push·digest 서명·verify·SBOM 업로드를 수행한다.
  실제 runner 도구 설치, GHCR package write 권한·OIDC 정책·서명·자산 업로드는 미검증이다.
  이미지 빌드는 linux/amd64이며 web은 SaaS 호스트 인자로 빌드한다. 고객 호스트 재빌드는 별도 서명이 필요하다.
  GitHub Release 생성 후 image job이 실패하면 Release만 존재할 수 있으므로 job 결과와 자산을 함께 확인해야 한다.
- no-outbound는 기존 JFrog·webhook·OSV 경로를 재사용한다. CLI 가드와 API·CLI·Compose/Helm 단위 테스트를
  추가했다. 일반 S3 내부 통신까지 차단하는 전역 네트워크 격리를 뜻하지 않는다.
  보안 체크리스트의 Enterprise 2개 항목은 **미체크**이며 자체 설치 고객 gateway 환경 대기 사유를 남겼다.
- CA 보존·백업/복원, unsigned 이미지 거부, 고객 gateway TLS·SNI·인증 실패 실측은 남아 있다.

## 정적 확인

- `git diff --check`: 종료 0.
- `bash -n scripts/enterprise-kind-proof.sh`: 종료 0.
- 새 Python unittest 파일과 workflow/kind의 Python heredoc: AST 구문 분석 성공.
- release/Compose/override/values/OpenAPI YAML 및 values schema JSON 파싱 성공.
- 루트·Enterprise 환경 예제 byte-for-byte 동일.
- 로컬 `cosign`, `syft` 실행 파일 경로 존재 확인. runner 설치 확인을 대신하지 않는다.
- graphify AST 인덱스 갱신 완료. 기존 다른 파일 2개의 parser 경고와 Terraform parser 의존성 누락 경고가 있다.
- 테스트는 **실행 0건(사용자 지시)**. 성공·실패·skip 판정 근거가 없다.
  OpenAPI 생성기도 실행하지 않아 생성 타입 재생성 일치는 사용자 검증이 필요하다.

## 변경 파일과 역할

| 파일 | 역할 |
|---|---|
| `server/Sources/RegistryAPI/Auth/AdministratorPasswordReset.swift` | 로컬 관리자 1회 복구 링크 발급 |
| `server/Sources/RegistryAPI/Auth/AccountRecoveryController.swift` | 메일 없는 확인 API와 별도 capability |
| `server/Sources/RegistryAPI/Logging/RedactingLogHandler.swift` | SMTP_PASSWORD 파일 값 redaction 목록 |
| `server/Sources/RegistryCLI/Commands/AdminCommands.swift` | admin reset-password --email |
| `server/Sources/RegistryCLI/SwiftRegistryCLI.swift` | admin 등록·애플리케이션 수명 공유 |
| `server/Sources/RegistryCLI/Commands/JFrogCommands.swift` | 주입 환경 no-outbound 선행 차단 |
| `server/Tests/RegistryAPITests/AccountActionTokenDBTests.swift` | 관리자 링크 해시 저장·단일 사용 테스트 |
| `server/Tests/RegistryAPITests/AccountRecoveryRouteTests.swift` | disabled 발송 거부·확인 경로 테스트 |
| `server/Tests/RegistryAPITests/JFrogRouteTests.swift` | API no-outbound DNS/HTTP 이전 차단 테스트 |
| `server/Tests/RegistryCLITests/JFrogCommandTests.swift` | CLI no-outbound 환경 전달 테스트 |
| `contracts/openapi/management-v1.yaml` | passwordResetConfirmation 계약 |
| `web/lib/api/management.ts` | 계약 타입 수동 동기화 |
| `web/components/AccountRecovery.tsx` | 관리자 링크 확인 capability 사용 |
| `web/components/AccountRecovery.test.tsx` | disabled 메일의 관리자 링크 화면 테스트 |
| `docker-compose.prod.yml` | SMTP·billing·OSV·no-outbound 설정 전달 |
| `.env.prod.example` | Enterprise 설정 예제 정본 |
| `infra/enterprise/install/.env.prod.example` | 정본과 동일한 설치 예제 |
| `infra/enterprise/install/docker-compose.prod.yml` | 정본+Enterprise override 포함 |
| `infra/enterprise/install/enterprise.override.yml` | billing false 고정 |
| `infra/enterprise/README.md` | 한국어 설치·업그레이드·복구·서명 문서 |
| `infra/helm/swift-registry/values.yaml` | optional web·noOutbound 기본값 |
| `infra/helm/swift-registry/values.schema.json` | 새 값의 스키마 |
| `infra/helm/swift-registry/templates/_helpers.tpl` | API no-outbound 전달·billing/OSV 비활성 |
| `infra/helm/swift-registry/templates/deployment-worker.yaml` | worker 설정 전달 |
| `infra/helm/swift-registry/templates/deployment-web.yaml` | digest 고정 web Deployment·Service |
| `scripts/enterprise-kind-proof.sh` | 폐기형 kind publish·resolve 검증 스크립트 |
| `.github/workflows/release.yml` | self-hosted GHCR·SPDX·OIDC 서명·verify job |
| `scripts/tests/test_enterprise_release.py` | 릴리스 트리거·권한·서명 구조 테스트 |
| `scripts/tests/test_enterprise_configuration.py` | Compose·Helm 설정 전달 테스트 |
| `docs/security-checklist.md` | Enterprise 2항목의 고객 환경 대기 사유 |
| `docs/s7-enterprise/plan.md` | 실행하지 않은 상태와 구현 기록 |
| `CHANGELOG.md` | 미릴리스 변경 요약 |
| `docs/s7-enterprise/implementation-report.md` | 이 파일: 전체 파일 목록·인계·미검증 경계 |

로컬 graphify 산출물은 인덱스일 뿐 제품 변경 파일이나 커밋 대상이 아니다.
되돌릴 때 위 파일의 이번 diff만 역적용하고 기존 사용자 변경과 운영 데이터·키·볼륨은 보존한다.
