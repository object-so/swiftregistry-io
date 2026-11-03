# s5b 패키지·서명 구현 인계

2026-11-03, `feature/s5b-packages-signing`. 사용자 요청에 따라 브랜치 이동·커밋·푸시·빌드·테스트를
실행하지 않았다. 운영·로컬 CA 키 파일에도 접근하지 않았다. 새 의존성은 추가하지 않았다.
기존 `.gitattributes`, `.serena/project.yml`, `.playwright-mcp/` 변경은 보존했다.

## 동작과 결정

- visibility: 세션 owner만 변경한다. 조직 행 → owner 행 잠금과 같은 트랜잭션 안에서 패키지 조회,
  정확한 `scope.name` 확인, 구독 effectiveTier의 EntitlementCheck 검사, 변경과 감사 기록을 수행한다.
  Free private 전환은 403 problem+json의 `요금제 한도`로 응답한다.
- CA: CSR 서명과 키를 검증한다. subject와 확장은 서버가 조직 정보로 고정한다. P-256 또는 RSA
  2048비트 이상을 발급하며, 현재 SwiftPM 게시 CMS 형식은 기존대로 ECDSA P-256이다.
  인증서는 blocked + pending으로 저장한다. CA 신뢰 등록과 인증서 승인은 별도 owner 작업이다.
- CA 교체: 발급에는 현재 키만 사용한다. 명시적인 registry-ca 신뢰 승인 시 현재·이전 공개 루트를
  조직에 등록한다. 기존 DB 신뢰 루트는 자동 삭제하지 않는다. CA ID는 DER SHA-256, 버전은 serial이다.
- 폐기: 같은 조직·공개키의 인증서를 모두 영구 폐기한다. 기존 PATCH revoked도 폐기 이력을 기록하고
  active/blocked로 되돌릴 수 없다. 같은 키의 새 인증서 업로드에도 폐기가 상속된다. 마이그레이션은
  기존 revoked 행을 `legacy revocation` 사유로 이관한다. 게시 검증과 저장 직전 검사는 기존 공개키
  상태 확인 경로를 재사용한다. CRL은 공개 JSON이고 사유도 공개된다.
- 인증서 상세는 기존 status를 호환 보존하고 `approvalStatus`로 pending을 구분한다. serial, EKU,
  체인 subject 목록, 해당 인증서 지문으로 서명한 조직 내 릴리스 목록을 추가했다.
- 패키지 목록의 signed는 최신 SemVer 버전에 서명이 존재하는지 뜻한다. 실시간 재검증 결과나
  다운로드 수를 꾸미지 않는다.

## 파일 목록과 역할

| 파일 | 역할 |
|---|---|
| `server/Sources/RegistryCore/Signing/RegistryCA.swift` | 파일 구성·CA 식별·PKCS#10 검증·고정 subject 발급·키 강도 검사 |
| `server/Sources/RegistryCore/Signing/CertificateMetadata.swift` | 인증서 serial·EKU·체인 메타데이터 |
| `server/Sources/RegistryCore/Entities/SigningCertificateRevocation.swift` | 폐기 엔티티와 추가형 마이그레이션·기존 폐기 이관 |
| `server/Sources/RegistryCore/Migrations/RegistryPersistence.swift` | 마지막에 폐기 마이그레이션 append |
| `server/Sources/RegistryAPI/Signing/PackageSigningDashboardController.swift` | visibility·패키지 상세·CSR·CA 승인·폐기·공개 CRL 경로와 트랜잭션 |
| `server/Sources/RegistryAPI/Signing/FluentSigningStore.swift` | 상세 응답·pending 표시·영구 폐기 및 폐기 상속·CA 인증서 승인 |
| `server/Sources/RegistryAPI/Signing/SigningController.swift` | 기존 본문 상한·no-store 응답 도우미 공유 |
| `server/Sources/RegistryAPI/Signing/SigningDTO.swift` | 인증서 상세 필드 추가 |
| `server/Sources/RegistryAPI/Orgs/OrgManaging.swift` | 패키지 요약의 버전 수·최신 버전·서명 여부 |
| `server/Sources/RegistryAPI/Orgs/FluentOrgStore.swift` | 조직 패키지별 릴리스·서명 집계 |
| `server/Sources/RegistryAPI/Orgs/OrgController.swift` | 목록 응답 필드 추가 |
| `server/Sources/RegistryAPI/Publish/FluentPublishStore.swift` | 기존 entitlement 함수를 visibility 경로와 공유 |
| `server/Sources/RegistryAPI/Logging/RedactingLogHandler.swift` | CA 파일 기반 키를 로그 마스킹 목록에 등록 |
| `server/Sources/RegistryAPI/Routes.swift` | 새 경로 등록 |
| `server/Tests/RegistryAPITests/RegistryCATests.swift` | 런타임 생성 키로 발급·CSR 위조·지원 키·미구성·이전 CA·폐기 검증 |
| `server/Tests/RegistryAPITests/SigningStoreDBTests.swift` | visibility 권한·Free 한도·감사, CA 503·명시 승인·상세·CRL, 영구 폐기 기대값 |
| `server/Tests/RegistryCoreTests/EntityTests.swift` | 마이그레이션 38개, suffix·dropLast 기대값 갱신 |
| `web/app/[locale]/(app)/dashboard/packages/page.tsx` | 인증된 패키지 목록 페이지 |
| `web/app/[locale]/(app)/dashboard/packages/[scope]/[name]/page.tsx` | 패키지 관리 페이지 |
| `web/app/[locale]/(app)/dashboard/signing/certificates/[id]/page.tsx` | 인증서 상세 페이지 |
| `web/components/PackagesManager.tsx` | 조직 선택·검색·버전 목록·이름 확인 visibility 대화상자 |
| `web/components/CertificateDetail.tsx` | 개요·체인·서명 릴리스 탭·폐기 확인 대화상자 |
| `web/components/CertificateIssuance.tsx` | 로컬 키 명령·CSR 파일/PEM 폼·별도 CA 신뢰 승인 |
| `web/components/SigningManager.tsx` | 목록에서 상세 링크, owner CSR 폼 연결 |
| `web/components/AppShell.tsx` | packages 사이드바 항목 |
| `web/components/PackagesManager.test.tsx` | 정확한 이름·대소문자·공백·저장 중 확인 차단 |
| `web/components/CertificateIssuance.test.tsx` | 개인키 입력 차단·발급만으로 CA 승인하지 않음 |
| `web/lib/api/dashboard-signing.ts` | 관리 호스트·세션·CSRF를 적용한 s5b API 호출 |
| `web/e2e/mock-api-server.mjs` | 세션별 패키지·CSR·인증서·폐기 mock |
| `web/e2e/packages-signing.spec.ts` | 3언어 × 2테마 패키지·CSR·폐기 흐름 및 스크린샷 저장 |
| `web/messages/{ko,en,ja}.json` | dash.nav·dash.packageManagement·signingUI 내부 번역 키 |
| `contracts/openapi/management-v1.yaml` | 새 경로와 상세·목록 필드 계약 |
| `web/lib/api/management.ts` | 로컬 openapi-typescript로 재생성한 계약 타입 |
| `docker-compose.prod.yml` | CA 파일 경로 환경변수 3개와 읽기 전용 디렉터리 마운트만 추가 |
| `CHANGELOG.md` | Unreleased 패키지·서명 변경 기록 |
| `docs/operations/signing-ca.md` | 한국어 생성·0400 권한·백업·복원·교체·유출 대응 절차 |
| `docs/s5-dashboard/s5b-implementation.md` | 이 인계 기록 |

## 확인한 것과 남은 검증

- 디자인 PNG 6개를 열어 구조를 확인했다.
- OpenAPI 생성: pnpm 스크립트는 버전 불일치로 exit 1. 기존 로컬 `openapi-typescript 7.13.0`을
  직접 실행하여 management와 registry 타입 생성 각각 exit 0. registry 타입은 변경되지 않았다.
- mock 서버의 `node --check` exit 0. `git diff --check` exit 0.
- Graphify AST 갱신 완료. 기존 파일 2개의 부분 파싱 경고와 Terraform 파서 부재 경고가 있었다.
  이 결과는 Swift/TypeScript 컴파일 증거가 아니다.
- 빌드·테스트 실행은 0회. XCTest·Swift Testing·Vitest·Playwright의 발견/통과/실패/skip 수는
  확인하지 않았다. 컴파일 성공이나 동작 성공을 주장하지 않는다.
- 실제 스크린샷은 생성하지 않았다. Playwright 실행 시 각 언어에서 다크 1280×900, 라이트
  390×844의 dashPackages·pkgManage·visibility-confirm·certificates·certDetail·revoke-confirm PNG를
  `testInfo.outputPath` 아래 저장하도록 작성했다. 디자인 픽셀 일치와 모바일 레이아웃은 미검증이다.
- RSA 2048 공개키 수용·1024 거부 검사는 추가했지만 실제 RSA CSR 발급 런타임 검증은 남아 있다.
  P-256·CSR 서명 실패·코드 서명 EKU·365일·이전 루트 검증 역시 작성된 테스트 실행이 필요하다.
- DB 테스트는 `RUN_DB_INTEGRATION_TESTS=1`과 폐기 가능한 테스트 전용 `DATABASE_URL`이 필요하며
  기존 스위트와 같이 스키마를 migrate/revert한다. 운영 DB로 실행하지 않는다.

재검증 후 문제가 있으면 위 파일의 작업 diff를 기준으로 되돌린다. 이미 마이그레이션된 환경에서는
폐기 이력과 영구 폐기 상태를 보존해야 하므로 운영 DB rollback은 별도 판단이 필요하다.
