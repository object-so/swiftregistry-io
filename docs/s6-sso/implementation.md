# s6 SSO 구현 인계 — 2026-11-03

브랜치 `feature/s6-sso`. 커밋·push·브랜치 변경·빌드·테스트·Keycloak 스크립트 실행은 하지 않았다.
기존 `.gitattributes`, `.serena/project.yml`, `.playwright-mcp/` 변경은 이번 구현에 포함하지 않는다.

## 구현 범위

- Enterprise `effectiveTier(...).limits.sso` 기준 owner 전용 GET/PUT 설정. 다른 플랜은 403 `요금제 한도`.
- OIDC authorization code, S256 PKCE, nonce, 브라우저 쿠키에 결속된 state. 서버 요청은 10분·1회 사용이며,
  토큰 교환 이전의 별도 트랜잭션에서 소비한다. 설정 revision 변경 시 기존 시도를 폐기한다.
- `swift-crypto`의 Crypto와 기존 패키지의 `_CryptoExtras` 제품으로 RS256/ES256 검증을 구현했다.
  새 Swift 패키지는 추가하지 않았다. kid 유일성, 알고리즘·키 종류, iss/aud/azp/exp/iat/nbf/nonce,
  검증된 이메일과 정확한 허용 도메인을 확인한다. iat은 현재보다 최대 30초 미래·600초 과거만 허용한다.
- discovery/token/JWKS는 HTTPS만 사용한다. 각 요청 5초, 응답 최대 1MiB, redirect 금지.
  confidential client는 discovery가 광고한 `client_secret_basic` 또는 `client_secret_post`를 사용한다.
- 기존 로컬 계정과의 연결은 지원하지 않는다. 별도의 명시적 계정 연결 기능이 필요하며, 이메일이 같아도 자동 연결하거나 세션을 발급하지 않는다.
  로그인은 조직·issuer·sub에 결속된 SSOIdentity로 식별한다. 신규 계정은 일반 가입 설정과 무관하게 member로
  JIT 생성하고 이메일 검증 증거·`sso.jit.created` 감사를 남긴다. 세션 발급과 CSRF 쿠키는 기존 경로를 재사용한다.
- SSO 강제 조직 멤버의 비밀번호·패스키 로그인을 거부한다. owner도 패스키로 우회할 수 없다.
  owner 비상 경로에는 비밀번호와 등록된 TOTP가 필요하며 `sso.owner.emergency` 감사가 남는다.
  복구 코드는 비상 TOTP를 대신하지 않는다. 여러 강제 조직 중 하나라도 비-owner 멤버면 비상 접근을 거부한다.
- client secret과 PKCE verifier는 별도 HKDF 도메인·조직 AAD를 사용하는 AES-GCM으로 봉인한다.
  설정 응답에는 client_secret을 넣지 않고 has_client_secret만 반환한다.

## SAML 미구현 결정

요청에서 허용한 대체 범위에 따라 SAML을 구현하지 않았다. Foundation XMLParser 이벤트만으로
namespace 문맥과 canonical byte 표현을 재구성하면서 Exclusive C14N의 inclusive namespace prefix,
namespace 재선언, 상속된 xml 속성, 참조 ID 유일성·서명 대상 Assertion 선택·wrapping 방어까지 정확히
보장하는 구현과 상호운용 증거를 이번 제약 안에서 제공할 수 없다고 판단했다. 단순 XML 재직렬화를
서명 검증으로 취급하지 않는다. XML/ACS 경로 자체를 등록하지 않으며 PUT protocol=saml은 422다.
SAML 카드는 미지원 사유를 표시한다. Keycloak SAML 클라이언트는 참조용이며 비활성이다.

## 도메인 검증의 제한

`allowed_domains`는 IdP가 email_verified=true로 증명한 이메일을 제한한다. DNS 도메인 소유권 검증은
구현하지 않았다. `verified_domain`은 읽기 전용으로 유지하고 PUT의 사용자 입력을 신뢰하지 않는다.
화면에 소유권 미검증·DNS 검증 미제공을 명시했다. 이는 실제 도메인 소유권 검증 완료가 아니다.

## 실행 전 설정과 검증 경계

- `APP_ORIGIN`: 기존 세션/패스키와 같은 신뢰된 앱 origin. callback은 `/api/sso/callback`이다.
- `SSO_IDP_AUTHORITIES`: 서버가 통신할 수 있는 운영자 지정 `host:port`의 쉼표 목록. 예:
  `idp.example.com:443`. 기본 빈 목록으로 외부 통신을 거부한다. discovery/token/JWKS의 모든 authority가
  목록에 있어야 한다. 조직 owner가 이 목록이나 TLS trust를 변경할 수는 없다. DNS/네트워크와 해당 호스트는
  운영자가 신뢰해야 하며, 이 설정은 DNS rebinding을 격리하는 네트워크 방화벽을 대신하지 않는다.
- `SSO_LOCAL_CA_CERTIFICATE`: 비운영 환경의 loopback IdP에 한정된 공개 CA 인증서 경로.
  운영에서는 무시한다. 인증서 검증 자체를 끄는 옵션은 없다.
- `scripts/sso-keycloak-proof.sh`: 사전 빌드된 바이너리(또는 `SSO_PROOF_BINARY`), Docker Compose,
  curl, openssl, python3 필요. loopback 18080/18443/15439 포트를 사용한다. 실행별 Compose project와
  임시 TLS 파일, 일회용 PostgreSQL을 만들고, 기동·마이그레이션·owner 생성·Enterprise 설정 후
  SIGNUP_ENABLED=false로 서버를 재기동한다. curl로 IdP 로그인·callback·세션 /me·JIT 감사를 확인한다.
  종료·실패 시 소유한 프로세스·컨테이너·네트워크·볼륨·임시 파일과 실행 전에 없던 이미지 태그를 정리하고
  부재를 재조회한다. 공유되어 삭제되지 않는 이미지 등 정리 실패는 실패 종료하고 임시 근거를 남긴다.
  기존 이미지/캐시는 보존한다. 기존 운영 DB·개인키·인프라는 사용하지 않는다.
- DB 테스트는 RUN_DB_INTEGRATION_TESTS=1과 **일회용 DATABASE_URL**이 필요하다. autoRevert가 있으므로
  보존할 DB를 지정하면 안 된다. 이 파일의 DB 테스트 7개와 Core 테스트 3개는 작성했으며 실행·발견 건수는 미검증이다.
- Playwright는 ko/en/ja 각각 dark 1280×900, light 390×844 및 slug 로그인 시나리오 총 7개를 정의했다.
  `sso.spec.ts`가 실행 시 testInfo.outputPath에 PNG를 저장한다. 이 작업에서는 테스트·브라우저를 실행하지
  않았으므로 실제 스크린샷·픽셀 비교·반응형 동작·Keycloak 상호운용·Linux 컴파일을 입증하지 않는다.
- 정적 검사: git diff --check, bash -n, mock 서버 node --check, 메시지/realm JSON 파싱만 성공했다. pnpm 래퍼는 프로젝트의 9.15.4와
  설치된 11.5.1 불일치로 gen:api 실행을 거부했다. 전역 설정·의존성을 변경하지 않고 기존 로컬
  openapi-typescript 7.13.0 바이너리로 관리 API 타입 생성에 성공했다. 타입 생성은 컴파일/테스트가 아니다.
- Graphify AST 인덱스를 갱신했다. 기존 두 테스트 파일의 파서 오류와 Terraform 파서 미설치 경고가 있었으며
  새 SSO 파일의 컴파일 성공을 의미하지 않는다. Serena MCP 도구는 세션에서 제공되지 않았다.
- 배포 edge의 `/api/sso/*` 전달·callback URL·origin·TLS는 이번 인프라 변경 금지 범위에서 변경하지 않았다.
  실제 제공자 운영 배포와 프록시 설정은 별도 확인이 필요하다.

## 파일과 역할

| 파일 | 역할 |
|---|---|
| `server/Sources/RegistryCore/Entities/OrganizationSSO.swift` | 조직 설정·일회용 시도 모델, append 마이그레이션 |
| `server/Sources/RegistryCore/Migrations/RegistryPersistence.swift` | 마이그레이션 끝에 추가 |
| `server/Sources/RegistryCore/Auth/TokenHasher.swift` | 조직에 결속된 SSO AES-GCM 봉인/복호화 |
| `server/Sources/RegistryCore/Auth/OIDCIdentity.swift` | JWT/JWKS RS256·ES256와 claim 검증, PKCE |
| `server/Package.swift` | 기존 swift-crypto의 _CryptoExtras 제품 및 Core 테스트 Crypto 제품 연결 |
| `server/Sources/RegistryAPI/SSO/OIDCTransport.swift` | HTTPS·허용 authority·timeout·크기 제한·테스트 주입 |
| `server/Sources/RegistryAPI/SSO/SSOController.swift` | owner GET/PUT, start/callback, JIT·세션·감사 |
| `server/Sources/RegistryAPI/SSO/SSOLoginPolicy.swift` | 강제 조직 membership과 owner 비상 접근 정책 |
| `server/Sources/RegistryAPI/Auth/AuthController.swift` | SSO 라우트 등록, 정책 오류 응답 보존 |
| `server/Sources/RegistryAPI/Auth/AccountSecurityStore.swift` | 비밀번호/TOTP 강제 정책과 비상 감사 |
| `server/Sources/RegistryAPI/Auth/FluentSessionStore.swift` | password-only fallback의 강제 정책 우회 차단 |
| `server/Sources/RegistryAPI/Auth/PasskeyController.swift` | 강제 조직의 패스키 로그인 거부 |
| `server/Tests/RegistryCoreTests/EntityTests.swift` | append 순서와 42개 마이그레이션 기대값 |
| `server/Tests/RegistryCoreTests/OIDCIdentityTests.swift` | 런타임 RSA/EC 키, 고정 시각 claim 검증·위조·봉인 |
| `server/Tests/RegistryAPITests/SSODBTests.swift` | 가짜 IdP, HTTP·DB 로그인/거부/재사용/권한/비상 경로 |
| `contracts/openapi/management-v1.yaml` | SSO API 요청·응답·미지원 경계 |
| `web/lib/api/management.ts` | OpenAPI 생성 타입 |
| `web/components/SSOSettings.tsx` | SAML/OIDC 카드, 설정 폼·강제 정책·도메인 상태·복구 안내 |
| `web/components/SSOLogin.tsx` | 조직 slug 로그인 시작 |
| `web/app/[locale]/(app)/sso/page.tsx` | owner 조직 선택·인증·요금제 제한 화면 |
| `web/app/[locale]/(auth)/login/page.tsx`, `web/components/AuthForm.tsx` | 로그인 화면의 SSO 진입 |
| `web/components/AppShell.tsx` | SSO 내비게이션 |
| `web/middleware.ts`, `web/middleware.test.ts` | 앱 호스트 경계에 /sso 추가 |
| `web/messages/{ko,en,ja}.json` | sso·auth·dash.nav 해당 객체의 번역 키만 삽입 |
| `web/e2e/mock-api-server.mjs` | 세션별 SSO 설정 mock과 slug 시작 fixture |
| `web/e2e/sso.spec.ts` | 설정 저장·비밀값 미노출·3언어/2크기 캡처·slug 진입 |
| `infra/sso/keycloak-compose.yml`, `infra/sso/realm.json` | 고정 버전 로컬 IdP·DB, OIDC/참조용 SAML 클라이언트와 테스트 계정 |
| `scripts/sso-keycloak-proof.sh` | 사용자가 실행할 로컬 end-to-end 재현과 소유 리소스 회수 |
| `CHANGELOG.md`, `docs/s6-sso/implementation.md` | 변경 기록과 미검증 경계·인계 |

## 참고한 API 원문

- [swift-crypto RSA 구현](https://github.com/apple/swift-crypto/blob/3.12.3/Sources/_CryptoExtras/RSA/RSA.swift)
- [Keycloak 26.0.8 릴리스](https://www.keycloak.org/2025/01/keycloak-2608-released)

되돌릴 때는 위 제품 파일의 이번 변경만 제거한다. DB를 실제 적용했다면 신규 마이그레이션 revert는 SSO
설정/진행 중 시도·SSO 계정 매핑을 삭제한다. 기존 사용자 변경에는 reset/restore를 적용하지 않는다.
