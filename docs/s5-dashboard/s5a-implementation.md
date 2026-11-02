# s5a 구현 인계 — 2026-11-03

브랜치 `feature/s5a-account-team`을 유지했다. 커밋·푸시·브랜치 전환·빌드·테스트·키 파일 접근·인프라 변경은 하지 않았다. 기존 `.gitattributes`, `.serena/project.yml`, `.playwright-mcp/`는 보존했다.

## 가정과 결정

- 여러 조직의 owner라면 기존 팀 화면처럼 slug 순 첫 owner 조직을 팀·설정 화면에서 관리한다.
- 초대 역할은 member/admin만 허용한다. 취소·재발급과 실제 수락을 구분하려고 `revoked_at`을 추가했다. 목록은 미수락·미폐기·미만료 초대만 반환한다.
- 메일 미설정·전달 실패에도 생성은 유지하며 `delivered:false`를 반환한다. 평문 초대 토큰을 API 응답으로 노출하지 않는다. 기존 MailSending 제공자만 사용한다.
- TOTP 확정 시 기존 세션 및 pending을 폐기한다. 화면은 복구 코드 10개를 1회 표시하고 재로그인을 안내한다. 비밀번호 재설정은 기존 TOTP를 해제하지 않는다.
- TOTP는 SHA1/6자리/30초, ±1 step이며 마지막 성공 step 이하를 거부한다. 복구 코드도 동일 사용자 잠금 아래 1회 소비한다. pending 실패는 예외를 던져 롤백하지 않고 트랜잭션 안에서 횟수·폐기를 확정한다.
- 패스키는 UV와 discoverable credential을 요구한다. rpID/origin은 APP_ORIGIN에서만 가져온다. challenge는 DB 해시·용도·브라우저 쿠키·등록 세션으로 결속하며 5분/1회다. 사용자가 설정한 마지막 패스키는 비밀번호가 있거나 다른 패스키가 있을 때 삭제할 수 있다.
- 로그인 복귀 query에는 `/locale/invite` 경로만 둔다. 토큰은 로그인 화면에서도 실제 fragment로 남겨 HTTP query 로그에 보내지 않는다.
- 정책 토글·이메일 변경·SSO·웹훅·알림·패키지·결제는 구현 범위에 넣지 않았다. 디자인의 카드·간격·색상 계열을 재사용하고 실제 지원되는 동작만 노출한다.

## 검증 경계와 확신이 없는 부분

- `git diff --check`: exit 0. `node --check web/e2e/mock-api-server.mjs`: exit 0. 메시지 JSON과 OpenAPI YAML은 정적 파싱했다.
- API 타입 생성: `pnpm --dir web run gen:api`는 설치 pnpm 11.5.1과 프로젝트 9.15.4 불일치로 exit 1. 전역 설정을 바꾸지 않고 기존 `web/node_modules/.bin/openapi-typescript` 7.13.0으로 관리·레지스트리 타입 생성을 수행해 각각 exit 0. registry 타입에는 변경이 없다.
- 사용자 지시로 빌드·lint/typecheck·XCTest·Vitest·Playwright는 실행하지 않았다. 테스트 실행·실패·skip 수와 실제 스크린샷 결과는 없다. 작성된 테스트의 통과를 주장하지 않는다.
- WebAuthn 의존성은 요청한 URL과 `from: "1.0.0-alpha"` 그대로다. 현재 공개 태그에 beta.1이 있어 그 API의 `WebAuthnManager(configuration:)`와 finish 메서드를 기준으로 작성했다. 의존성 resolve·Package.resolved 갱신·컴파일은 하지 않아 실제 선택 버전 및 Swift 6 컴파일, credential JSON 호환성을 확인해야 한다. 공개 소스 참고: https://github.com/swift-server/webauthn-swift 및 https://raw.githubusercontent.com/swift-server/swift-webauthn/1.0.0-beta.1/Sources/WebAuthn/WebAuthnManager.swift
- 패스키 실제 등록·서명 성공, 브라우저 UV·카운터 동작, SES/Mailpit 전달, PostgreSQL 잠금 경합과 마이그레이션, Linux Swift 호환성은 미검증이다. 테스트에는 challenge 결속/재사용 거부가 있고 실제 WebAuthn 성공 ceremony fixture는 아직 없다.
- 스크린샷은 Playwright 실행 시 testInfo.outputPath의 team.png/settings.png/account.png로 저장하도록 작성했다. 현재 생성된 화면 증거는 없다.
- graphify AST 인덱스를 로컬 갱신했다. 기존 다른 Swift 테스트 2개 파서 경고와 Terraform 파서 누락 경고가 있다. 그래프 갱신은 컴파일 증거가 아니다.
- Serena 도구가 세션에 노출되지 않아 활성화하지 못했다. CodeGraph와 graphify로 탐색했다.

## 사용자 실행 권장 확인

1. 허용 환경에서 서버 의존성 resolve 후 `swift build --package-path server --build-tests`로 WebAuthn 타입/버전을 먼저 확인한다.
2. 테스트 전용 PostgreSQL에서 `RUN_DB_INTEGRATION_TESTS=1`과 테스트용 DATABASE_URL로 새 DB 테스트를 실행한다. 기존 DB 테스트 harness처럼 마이그레이션을 revert하므로 운영·보존 DB에 실행하면 안 된다.
3. 전체 서버·웹 검증과 `web/e2e/account-team.spec.ts`를 실행하고, 3개 언어의 두 viewport 스크린샷을 디자인과 대조한다.
4. 실제 인증기로 패스키 등록·로그인·삭제, 실제 인증 앱으로 TOTP·복구 코드·재로그인을 확인한다.

## 파일과 역할

| 파일 | 역할 |
|---|---|
| `CHANGELOG.md` | 미릴리스 변경과 미검증 상태 기록 |
| `contracts/openapi/management-v1.yaml` | 새 계정·초대·패스키 계약과 로그인 202 응답 |
| `server/Package.swift` | 허용된 WebAuthn 패키지 1개와 API target product 연결 |
| `server/Sources/RegistryAPI/Auth/AuthController.swift` | 비밀번호 로그인 분기, TOTP 단계, 공통 세션·쿠키 응답 |
| `server/Sources/RegistryAPI/Auth/AccountController.swift` | 프로필·비밀번호·삭제·TOTP·계정 보안 조회 라우트 |
| `server/Sources/RegistryAPI/Auth/AccountSecurityStore.swift` | 사용자 잠금, TOTP 암호화·재사용 방지·복구 코드·pending·세션·삭제 보호 |
| `server/Sources/RegistryAPI/Auth/AccountSecurityBoundary.swift` | 계정 보안 응답과 오류의 no-store 및 problem 응답 |
| `server/Sources/RegistryAPI/Auth/PasskeyController.swift` | 브라우저 결속 challenge 발급·1회 소비, WebAuthn 검증·등록·삭제·로그인 |
| `server/Sources/RegistryAPI/Auth/FluentSessionStore.swift` | 기존 세션 발급 seam의 TOTP 우회 차단 |
| `server/Sources/RegistryAPI/Auth/SessionManaging.swift` | 추가 인증 필요 오류 |
| `server/Sources/RegistryAPI/Auth/SessionStoreConfiguration.swift` | 운영 계정 보안 스토어 팩토리 |
| `server/Sources/RegistryAPI/Orgs/InvitationController.swift` | 초대 API, 메일 전달 결과, 조직 이름·삭제 라우트 |
| `server/Sources/RegistryAPI/Orgs/InvitationStore.swift` | owner 잠금, 초대 교체·수락·취소·감사, 조직 삭제 패키지 보호 |
| `server/Sources/RegistryAPI/Mail/MailSending.swift` | 기존 MailSending 인스턴스를 초대에도 공유 |
| `server/Sources/RegistryAPI/Middleware/RegistryRateLimitMiddleware.swift` | 인증·TOTP·패스키 발급의 기존 IP 요청 제한 적용 |
| `server/Sources/RegistryCore/Auth/TOTP.swift` | HMAC-SHA1 RFC 6238 및 base32, ±1 step 검증 |
| `server/Sources/RegistryCore/Auth/TokenHasher.swift` | pepper HKDF 키 유도와 사용자 결속 AES-GCM |
| `server/Sources/RegistryCore/Entities/OrganizationInvitation.swift` | 조직 초대 및 수락·폐기 상태 |
| `server/Sources/RegistryCore/Entities/UserTOTP.swift` | 암호화 비밀, 확정 시각, 마지막 사용 step |
| `server/Sources/RegistryCore/Entities/UserRecoveryCode.swift` | 해시 복구 코드와 사용 시각 |
| `server/Sources/RegistryCore/Entities/UserPasskey.swift` | 공개 키·credential ID·counter·표시 이름 |
| `server/Sources/RegistryCore/Entities/AuthenticationChallenge.swift` | 해시 pending·challenge, 용도·결속·만료·실패 횟수 |
| `server/Sources/RegistryCore/Migrations/CreateAccountTeamSecurity.swift` | 새 테이블·FK·유일성·역할·횟수 제약 |
| `server/Sources/RegistryCore/Migrations/RegistryPersistence.swift` | 기존 마이그레이션 끝에 append |
| `server/Tests/RegistryCoreTests/TOTPTests.swift` | RFC 벡터·시간 경계·재사용·암호화 결속 테스트 |
| `server/Tests/RegistryAPITests/AccountTeamSecurityDBTests.swift` | 초대·메일 미설정·2FA·복구·삭제·세션 폐기·challenge DB/HTTP 테스트 |
| `server/Tests/RegistryAPITests/RegistryRateLimitTests.swift` | 새 인증 라우트 IP 예산 테스트 |
| `web/app/[locale]/(app)/team/page.tsx` | 멤버 목록과 초대 관리 연결 |
| `web/app/[locale]/(app)/team/team.test.tsx` | 새 초대 조회 seam에 기존 테스트 적용 |
| `web/app/[locale]/(app)/account/page.tsx` | 계정 SSR 인증·보안 상태 조회 |
| `web/app/[locale]/(app)/settings/page.tsx` | owner 조직 선택과 설정 화면 |
| `web/app/[locale]/(auth)/invite/page.tsx` | 초대 수락 진입 화면 |
| `web/app/[locale]/(auth)/login/page.tsx` | 로그인 보안 라벨 전달 |
| `web/components/TeamInvitations.tsx` | 초대 생성·전달 상태·대기 목록·취소 |
| `web/components/AccountSettings.tsx` | 프로필·비밀번호·TOTP·복구 코드·패스키·삭제 dialog·조직 설정 |
| `web/components/AcceptInvitation.tsx` | fragment 토큰 소비, 로그인 후 복귀; 토큰을 query에 넣지 않음 |
| `web/components/AuthForm.tsx` | TOTP/복구 코드 단계, 브라우저 패스키 로그인 |
| `web/components/AuthForm.test.tsx` | 코드 확인 전 이동하지 않는 로그인 테스트 |
| `web/components/AppShell.tsx` | settings·account 내비게이션과 활성 경로 |
| `web/lib/api/account.ts` | 기존 CSRF 방식의 계정 API 호출 및 DTO |
| `web/lib/api/management.ts` | 기존 도구로 생성한 관리 API 타입 |
| `web/lib/auth/passkeys.ts` | navigator.credentials 직접 사용, binary/base64url 변환, 안전한 복귀 경로 |
| `web/lib/auth/passkeys.test.ts` | binary 변환·외부 복귀 차단 테스트 |
| `web/e2e/mock-api-server.mjs` | 세션별 초대·계정·TOTP·패스키 mock 엔드포인트 |
| `web/e2e/account-team.spec.ts` | ko/en/ja, 다크 1280×900·라이트 390×844의 상호작용·스크린샷 시나리오 |
| `web/middleware.ts` | 새 앱 화면의 앱 호스트 제한 |
| `web/middleware.test.ts` | 새 화면 호스트 제한 테스트 범위 |
| `web/messages/ko.json` | 해당 auth·nav·team·account·settings 키만 국소 삽입 |
| `web/messages/en.json` | 해당 auth·nav·team·account·settings 키만 국소 삽입 |
| `web/messages/ja.json` | 해당 auth·nav·team·account·settings 키만 국소 삽입 |

## 되돌리기와 자원

커밋 전이므로 이 목록의 변경만 검토해 제거할 수 있다. 기존 사용자 변경은 대상이 아니다. 마이그레이션을 적용한 후 revert하면 새 초대·2FA·패스키 자료가 삭제되므로 별도 검토가 필요하다. 실행한 서버·기기·컨테이너·DB는 없고 자체 임시 생성 스크립트는 회수했다. 로컬 graphify 인덱스와 그 백업은 저장소 규칙에 따른 탐색 자료이며 커밋하지 않았다.
