# GitHub·Google 소셜 로그인

#589의 조사·구현 원장이다. 착수 기준은 develop `6b8c90e49203cb7e9038b34386f104ad2e167a37`이며,
해당 push CI 43486084696의 필수 9개 작업과 `ci-success`는 모두 성공했다.
이 문서는 제품 구현·실제 공급자 로그인·운영 배포의 완료 증거가 아니다.

## 착수 시점 실측

`AuthController.boot`에는 비밀번호·패스키·조직 SSO가 등록돼 있지만 소셜 로그인 경로는 없다.
`AuthForm`도 GitHub·Google을 후속 구현으로 명시한다. 2026-11-14 익명 격리 Playwright에서
현재 운영 `/ko/login`의 공급자 버튼 0개, 폼 2개를 확인했다. 입력·제출은 하지 않았고 소유 탭을 닫았다.
운영 이미지 SHA나 다른 계정의 인증 상태를 이 관찰로 추정하지 않는다.

## 신원과 정책

| 항목 | 결정과 이유 |
|---|---|
| GitHub 식별자 | 인증된 `/user`의 숫자 `id`. 변경 가능한 `login`이나 공개 email은 식별자로 쓰지 않는다. |
| GitHub 연락처 | 같은 교환 토큰으로 `/user/emails`를 조회해 검증된 primary 한 개를 요구한다. 비공개 email도 이 경로로 처리하며 부족·중복이면 안전하게 실패한다. |
| Google 식별자 | 서명 검증한 ID token의 `sub`. 허용 issuer 두 표기는 저장 시 `https://accounts.google.com`으로 통일한다. |
| 기존 계정 충돌 | email 일치로 자동 연결하지 않는다. 기존 로그인 수단으로 복귀하고 #590의 재인증된 연결을 사용한다. |
| 신규 가입 | 서버의 `SIGNUP_ENABLED`를 callback의 사용자 생성 트랜잭션에서도 재확인한다. 이미 연결된 계정의 로그인과 구분한다. |
| 조직 SSO | 공급자 로그인은 조직 SSO 증명이 아니다. 모든 enforced 멤버십을 확인하며 비밀번호 전용 긴급 owner 경로를 소셜 인증으로 확대하지 않는다. |
| MFA | 기존 계정의 TOTP·복구 제한을 유지한다. 외부 인증 성공만으로 최종 세션을 발급하지 않는다. |
| email 인증 | 공급자의 연락처 검증과 서비스의 복구·초대에 쓰는 email 인증을 구분한다. 같은 email로 기존 계정이나 조직에 합류시키지 않는다. |

두 공급자 모두 authorization code와 S256 PKCE를 사용한다. state·브라우저 binding·provider·정확한
callback origin·클라이언트 설정 revision·언어·허용 복귀 경로를 하나의 시도에 묶는다. 600초 만료와
일회성 소비를 적용하고 외부 token 호출 전에 시도 소비를 커밋한다. 실패가 시도를 되살리지 않는다.
Google은 nonce·issuer·audience/azp·서명·시간을 검증한다. 기존 OIDC 검증기의 조직 도메인 제한을
소셜 로그인 구현 때문에 제거하지 않는다.

외부 code·token·client secret·email은 Location이나 오류 문구·감사 detail에 복사하지 않는다.
callback은 고정된 사용자 콘솔의 로케일 경로로만 복귀하며 구 app의 복구 allowlist를 새 로그인에
확대하지 않는다. provider token은 신원 조회 후 저장하지 않고 버린다.

## 영향과 검증 범위

| 영역 | 필요한 작업 |
|---|---|
| RegistryCore | GitHub 응답 파서, 기존 OIDC 검증 재사용 경계, provider identity와 시도 영속 모델·순차 migration |
| RegistryAPI | 공급자 설정·capability·시작·callback·실패, 현재 세션/MFA/SSO/감사 경계의 결합 |
| 계약 | OpenAPI·생성 타입·API 호출부 및 허용 callback/origin 경로 대조 |
| 웹 | 현행 로그인 카드의 공급자 진입, ko/en/ja 실패·취소·가입 닫힘·MFA 안내와 안전한 복귀 |
| CLI·MCP | 레지스트리 토큰 인증·9개 도구에는 새 로그인 수단을 섞지 않는다. 별도의 브라우저 소셜 CLI 흐름은 추가하지 않는다. |
| 배포 | 기존 파일 기반 시크릿 공급 경로 사용, 공급자별 실제 등록 상태·callback·consent·테스트 사용자와 회수 증거 확보 |

2026-12-25에 `d23ce86`의 구현을 읽어 빠져 있던 면을 채운다. 시험은 이름과 본문만 확인했고 실행하지 않았다.

| 면 | 영향 | 근거와 이유 |
|---|---|---|
| DB migration | 있음 | `CreateSocialLogin`이 `social_identities`와 `social_login_attempts`를 만든다. |
| 권한 | 없음 | 소셜 로그인은 조직 역할이나 토큰 scope를 만들거나 바꾸지 않는다. 새 사용자는 가입이 열려 있을 때만 생기고 조직 소속은 없다. 확인된 TOTP가 있으면 세션 대신 MFA 단계로 보낸다. SSO를 강제하는 조직에 속한 사용자는 소유자를 포함해 거부한다. |
| 감사 | 있음 | 새 가입은 `auth.social.signup`, 실패는 `auth.social.login.failed`, 성공한 세션 발급은 `auth.login.succeeded`로 남는다. 실패 기록의 대상은 공급자 이름뿐이다. |
| 메일 | 없음 | `SocialLoginController.swift`는 메일을 보내지 않는다. 가입 이메일은 공급자가 확인한 주소를 쓴다. |
| 테스트 | 있음 | 서버는 `SocialLoginDBTests`, `SocialIdentityDBTests`, `SocialLoginContextTests`, `SocialLoginConfigurationTests`가, 웹은 `web/e2e/social-login.spec.ts`와 `web/e2e/social-callback-retry.spec.ts`가 다룬다. |
| fixture | 있음 | 공급자 응답은 모두 합성 값이다. 웹 E2E는 외부 OAuth 인증을 증명하지 않는다고 파일 첫머리에 적는다. |
| 운영 문서 | 있음 | `SOCIAL_SECRETS_DIR`을 `docker-compose.prod.yml`의 API 서비스에만 전달한다. 등록 절차는 [운영 연동 준비](#운영-연동-준비)에 있고 `docs/operations/`에는 소셜 로그인 절차가 없다. |

필수 거부 사례는 state/code 재사용, 다른 브라우저·provider·origin·client 설정, 중복 query,
nonce·서명·audience 불일치, 가입 닫힘, email 충돌·부족, SSO 강제, MFA 미완료, 감사 저장 실패다.
각각 사용자 안내→재시도/기존 로그인→도착 경로를 격리 fixture와 브라우저에서 확인한다.
## 구현·검증 경계

구현은 `/api/auth/social/providers`, 공급자별 `start`·`callback`, 54번째 migration의
`social_identities`·`social_login_attempts`, 웹 capability 표시와 실패·취소·추가 인증 안내에 걸친다.
기본 비활성에서는 공급자 버튼이 나타나지 않는다. 비밀번호 복구 시 기존 세션·자격 회수 트랜잭션에서
해당 사용자의 소셜 연결도 삭제하며 다른 사용자의 연결은 보존한다. 연결 추가·해제 UI는 #590 범위다.

2026-11-14 격리 Linux Swift 6.1에서 전체 테스트 빌드와 선택 인증·DB 검사에 성공했다.
XCTest 98건 중 Mailpit 1건은 생략, 실패 0건이며 Swift Testing 39건은 통과했다.
웹 전체 단위 테스트 1,137건과 생성 타입·lint·프로덕션 빌드가 통과했고, 최신 간격 변경 후 관련
31건을 재검증했다. Playwright 1.64.1 Chromium에서 ko/en/ja × 390/768/1440 다크 테마의
공급자 0/1/2개·44px 버튼·10px 간격·가로 넘침, 악성 URL 거부와 기존 세션 왕복 등 14건이 통과했다.
실행별 컨테이너·임시 소스·브라우저 캐시는 회수했다. 이 결과는 실제 IdP 인증이나 전체 CI 증거가 아니다.

추가로 SSO와 다른 로그인 수단의 대기 상태를 연결하고 떠난 화면의 늦은 SSO 응답을 무시한다.
회귀 테스트에서 새 2건의 실패를 확인한 뒤 수정했으며, 통합 사례를 포함한 관련 43건과
lint·타입 생성을 격리 환경에서 통과했다. 이 보완의 제품 커밋은 `360e331`이다.
초회 의존성 복사 단계의 시간 초과와 검증 도구 설정 오류는 제품 테스트 실패·성공으로 세지 않았다.
후속 검사는 같은 고정 SDK를 읽기 전용으로 참조하고 캐시만 임시 경로에 뒀으며 자원 회수를 확인했다.

develop `6a64804`의 CI에서는 XCTest 1,111건 중 명시적 fixture 6건이 생략됐고 실패는 0건이다.
Swift Testing 575건과 추가 S3 TLS 1건, 웹 E2E 575건이 통과했다. 다만 Enterprise 환경 예제 사본
누락으로 lint가 실패했고, Docker 빌드는 러너 서비스 중단으로 취소돼 전체 CI 수용으로 세지 않는다.
예제는 `6d4608c`에서 동기화하고 관련 3건을 격리 재검증했다. 그 통합 SHA `9f06aa1`의
CI 43575967777은 별도로 판정하며, `360e331`까지 포함한 최종 CI·제품 시각 대조·실제 메일·
공급자 로그인·운영 배포는 아직 남았다.

로컬 상세 원장은 `.agent/all-issues-execution/589-phase3-result.json`,
공개 검증 기록은 [서버·웹](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-6872622211),
[브라우저](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-6872669136)다.

## 화면 조합 검증 기록

로그인 화면의 상태를 언어(ko·en·ja), 테마(dark·light), 크기(390×844·1280×900)의 12조합에서 차례로 연다. 응답은 시험 안의 `page.route`와 `web/e2e/mock-api-server.mjs`가 만든다. 실제 공급자 로그인의 근거가 아니다.

| 상태 | 실행 | fixture | 확인한 화면 | 기록 경로 |
| --- | --- | --- | --- | --- |
| 공급자 조회 실패 | 자동 | `providers` 503 | 상태 안내 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 기본 로그인 | 자동 | `providers` 200(GitHub, Google) | 공급자 버튼 활성, 안내 없음 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 공급자 시작 실패 | 자동 | `providers` 200(GitHub, Google), `github/start` 503 | 오류 안내, 버튼 다시 활성 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 취소 복귀 | 자동 | `providers` 200(GitHub, Google), `?social=canceled` | 취소 안내 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 실패 복귀(가입 닫힘 포함) | 자동 | `providers` 200(GitHub, Google), `?social=failed` | 오류 안내. 서버는 가입 닫힘에도 같은 `failed`를 돌려준다. | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}`. 원인별 복귀는 `web/e2e/social-callback-retry.spec.ts` |
| 추가 인증 | 자동 | `providers` 200(GitHub, Google), `?social=totp` | 코드 입력과 안내 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 틀린 코드 | 자동 | 위와 같고 코드 확인을 모의 API가 거부 | 오류 안내 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |
| 복구 코드 | 자동 | 위와 같음 | 복구 코드 입력 | `web/e2e/social-login.spec.ts`의 `mock login screens {언어} {테마} {크기}` |

2026-12-25에 `70b56d7` 위의 커밋 전 작업 트리에서 실행했고 마지막 전체 실행에서 모두 통과했다. 이 시험은 `b5489cb`로 커밋했고 [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400)에서도 모두 통과했다. 도구 버전과 판정 항목은 [수용 원장](../p4-validation/acceptance-ledger.md#화면-시험의-실행-조건)에 있다. 수동 확인과 실제 공급자 확인은 이 기록에 없다. 가입을 닫은 `/signup` 화면에는 저장소 시험이 없다.

## 개정 시안과 재현

Claude Design을 Playwright로 직접 제어해 Opus 5.5 Low에서 로그인 상태를 개정했다.
주간 한도 초기화 후 무료 범위에서 수행했으며 유료 크레딧을 켜지 않았다. Object DS와
다른 페이지·DS 파일은 보존했다. #585 billing v6c와 비교해 변경 파일은 주 HTML과 thumbnail뿐이며,
주 HTML은 로그인 템플릿·상태·문구·해당 카드의 반응형 여백 범위로 대조한다.

원본은 `.design-reference/589-social-login/claude-design-v2.zip`에 보존하며 SHA-256은
`bfd28ecdaf6772e1ac502d4d62504fca9e25cc103ca6b7447f1733bcbf9845e6`이다.
원본과 시안 자체는 커밋하지 않는다. 3개 언어·두 테마·390×844/1280×900에서 상태 84건을
측정하고 캡처 72장을 확보했다. 이는 기존 사이트 전체 72개 화면을 다시 검증했다는 뜻이 아니다.
공급자 버튼 44px·열 간격 10px, 모바일 카드 24px·데스크톱 28px, 가로 넘침 없음,
대기 중 비활성화, 공급자 0/1/2개, MFA 코드/복구 코드 모드와 빈 값·잘못된 형식 차단을 확인했다.
639px/640px 경계의 카드 여백도 각각 24px/28px로 측정했다.

오프라인 동반 번들은 원본 HTML을 바꾸지 않고 이전에 검증한 support·React·ReactDOM·Babel
4개 런타임을 해시 대조해 함께 둔다. 네트워크 없는 격리 컨테이너의 새 브라우저 컨텍스트에서
12개 언어·테마·화면 크기 조합, 캡처 24장, 폰트 로드와 MFA 형식 검사를 확인했다.
Playwright 1.64.1과 공용 SDK 내 Chromium 153.0.8010.12를 사용했으며 외부 통신 성공은 0건이다.
원본 ZIP, 런타임 동반 번들, 실서비스 OAuth 인증 증거를 서로 구분한다. 로컬 원장은
`589-design-live-v2-result.json`, `589-design-padding-breakpoint.json`,
`589-design-offline-v2-companion.json`, `589-prototype-offline-result.json`이다.

## 운영 연동 준비

기본 compose는 두 공급자를 비활성화한다. HTTP API만 `SOCIAL_{GITHUB,GOOGLE}_ENABLED`,
`_CLIENT_ID`, `_CLIENT_SECRET_FILE`을 받으며 worker·migration·web에는 공급자 비밀을 전달하지 않는다.
`SOCIAL_SECRETS_DIR`은 저장소 밖 전용 디렉터리를 지정하고 `/run/social`에 읽기 전용으로 연결한다.
사용할 파일은 각각 `/run/social/github_client_secret`, `/run/social/google_client_secret`이다.
원문 환경변수 대신 파일 경로를 설정하고, 파일 회전 후 API를 재생성한다. 기존 시도는 설정 revision이
달라지면 거부된다. 비활성으로 되돌리면 새 소셜 로그인만 중단하며 기존 세션·연결 레코드를 삭제하지 않는다.

실제 활성화 전 다음 값을 공급자 관리 화면에서 확인하고 비밀을 제외한 근거를 남긴다.

| 준비물 | GitHub | Google |
|---|---|---|
| 전용 애플리케이션 | Swift Registry 소유 OAuth App과 관리권 | Swift Registry 전용 프로젝트·Web OAuth client와 관리권 |
| callback | `https://<현재 사용자 콘솔>/api/auth/social/github/callback` | `https://<현재 사용자 콘솔>/api/auth/social/google/callback` |
| 권한 | `read:user user:email` | `openid email` |
| 동의·실행자 | 허용 테스트 사용자·소유자 정책 확인 | consent 게시/테스트 상태·허용 테스트 사용자 확인 |
| 비밀 전달 | 저장소 밖 파일, API만 읽기 허용 | 저장소 밖 파일, API만 읽기 허용 |
| 회수 | 테스트 승인·연결·세션 및 실행별 fixture 목록 | 테스트 승인·연결·세션 및 실행별 fixture 목록 |

현재 기본 호스트는 app이며 console 전환 전 callback을 console로 임의 등록·활성화하지 않는다.
전환 시 새 origin·callback·재로그인을 함께 검증한다. 다른 제품의 클라이언트나 비밀을 재사용하지 않는다.

## 1차 자료

2026-11-14 조회:

- [GitHub OAuth web flow](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps): S256 PKCE와 code 교환·인증된 사용자 조회.
- [GitHub email API](https://docs.github.com/en/rest/users/emails): `user:email`, primary·verified·비공개 email.
- [Google OIDC](https://developers.google.com/identity/openid-connect/openid-connect): sub 기반 식별·nonce·issuer·audience·서명 검증.
- [Google discovery](https://accounts.google.com/.well-known/openid-configuration): 공식 endpoint와 S256 지원. 다른 제품의 OAuth 설명을 공급자 지원 증거로 사용하지 않는다.
- [OWASP OAuth2](https://cheatsheetseries.owasp.org/cheatsheets/OAuth2_Cheat_Sheet.html): PKCE·브라우저 결합·정확한 redirect 경계.
- [Vapor Client](https://github.com/vapor/docs/blob/main/docs/4.0/basics/client.md): 비동기 요청과 redirect 비허용 구성. 실제 SSRF/DNS/TLS 경계는 저장소 `OIDCTransport`를 대조한다.
- Sosumi·Xcode의 `ASWebAuthenticationSession` 문서는 native 클라이언트 참고다. 웹 서버 OAuth나 실제 공급자 검증으로 확대하지 않는다.

GitHub 개인·object-so 조직의 OAuth 앱 목록을 읽기 전용으로 확인했지만 전용 앱은 없었다.
Google Cloud는 로그인 화면이었으며 사용자는 지금 로그인할 수 없다고 답했다. 따라서 전용 프로젝트·
허용 테스트 사용자·등록 callback·client ID·consent·시크릿 전달 경로는 미확인이다.
기존 자격을 다른 제품에서 가져오거나 외부 등록 상태를 만들어내지 않는다.
실제 등록이나 설정 변경이 필요하면 구체적인 준비 결과를 제시하고 필요한 결정을 받는다.
