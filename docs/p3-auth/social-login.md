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

라이트 테마·1280×900/390×844 위험 상태, 실제 메일·공급자 로그인, 정식 전체 CI와 운영 배포는 남았다.
Claude Design은 Opus 5.5 Low 선택과 변경 확인만 완료했으며 주간 한도로 시안 개정은 미수행이다.
유료 크레딧을 활성화하지 않았다. 로컬 상세 원장은 `.agent/all-issues-execution/589-phase3-result.json`,
공개 검증 기록은 [서버·웹](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-6872622211),
[브라우저](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-6872669136)다.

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

실제 OAuth app 관리권·허용 테스트 사용자·등록 callback·client ID·consent·시크릿 전달 경로는 아직
확인하지 않았다. 기존 자격을 다른 제품에서 가져오거나 외부 등록 상태를 만들어내지 않는다.
실제 등록이나 설정 변경이 필요하면 구체적인 준비 결과를 제시하고 필요한 결정을 받는다.
