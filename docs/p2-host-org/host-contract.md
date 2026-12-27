# 공개·사용자·운영자 호스트와 경로 계약

기준 코드: `fe84e3baeda6640ab5ba6e1e67afd7f254985021`. 담당은 [P2-A #581](https://github.com/object-so/swiftregistry-io/issues/581), 선행 결정은 [ADR-0001](../adr/0001-console-host-and-passkey-boundaries.md)이다. 이 문서는 목표 계약이다. 현재 운영 조회·현재 코드·후속 실행의 기대값을 구분한다. 호스트·인증 수단·조직·역할의 조합별 판정과 강제 코드 위치, 테스트는 [조합표](host-auth-org-role-matrix.md)에 있다.

## 현재 상태와 결정

2026-12-27 [현행 호스트 유지 결정](infra-transition.md#현행-호스트-유지-결정)에 따라
사용자 콘솔은 `app.swiftregistry.io`에서 계속 제공한다. app 종료 날짜는 없다.
아래 소유권 표에서 console과 admin의 역할과 app의 복구 전용 역할은 전환을 재개할 때 적용할 목표다.
이 결정으로 DNS, 패스키 RP ID, 배포 설정을 바꾸지 않는다.

2026-11-09 KST 읽기 전용 조회에서 `www.swiftregistry.io`, `swiftregistry.net`, `www.swiftregistry.net`은 `swiftregistry.io`로 301 이동했다. `console.swiftregistry.io`와 `admin.swiftregistry.io`는 NXDOMAIN이었다. 공개 호스트의 `/ko/dashboard`는 app으로 307 이동했고, registry 호스트의 같은 경로는 404였다. 조회한 운영 배포 SHA는 미확인이다.

사용자는 www의 현행 301과 console의 새 RP ID를 선택했다. 기존 app 복구 경로는 전환 검증 중 유지한다. 선택 질문과 응답의 대리 기록은 ADR에 남겼다. 현재 코드의 `APP_ORIGIN`은 패스키 RP ID, 초대·복구 메일, OIDC callback, SAML ACS에 연결돼 있어 웹 링크만 바꾸어 전환하지 않는다.

## 호스트 소유권

다음 표는 전환 후의 계약이다.

| 호스트 | 소유 표면 | 금지·불변 조건 |
|---|---|---|
| `swiftregistry.io` | 공개 마케팅·문서·상태 | 사용자·운영자 세션 업무를 제공하지 않는다. |
| `www.swiftregistry.io` | 공개 별칭, io로 301 | 별도 정본·공유 세션을 만들지 않는다. |
| `swiftregistry.net`, `www.swiftregistry.net` | io로 301 | 사용자 콘솔의 두 번째 인증 origin으로 추가하지 않는다. |
| `console.swiftregistry.io` | 사용자 인증·조직 업무·사용자 관리 API | 새 패스키 RP ID. 서비스 운영자 권한을 수용하지 않는다. |
| `app.swiftregistry.io` | 전환 중 제한된 복구·기존 거래 처리 | 일반 콘솔과 신규 가입의 정본으로 사용하지 않는다. |
| `admin.swiftregistry.io` | 별도 운영자 인증·운영 업무 | 조직 owner/admin, 사용자 세션, 일반 가입으로 진입하지 못한다. |
| `registry.swiftregistry.io` | 기존 SwiftPM 프로토콜 | 호스트·경로·메서드·인증·협상 계약을 바꾸지 않는다. 관리 UI/API를 제공하지 않는다. |
| 기존 `ARTIFACT_HOST` | 기존 서명 다운로드 | 정확한 Host·path·서명 query·Range를 보존한다. 새 도메인 이름을 추정하거나 redirect하지 않는다. |

registry의 `/api/client/1.0.0`처럼 scope가 `api`인 합법적인 프로토콜 경로를 관리 API로 오인하지 않는다. `/api/*` 전체를 막는 새 통합 규칙으로 기존 matcher를 대체하지 않는다.

소스에 없는 운영자 페이지/API는 #591~#595에서 명시적으로 구현·인가될 때까지 제공하지 않는다. admin을 사용자 web/API의 무조건 프록시로 열지 않는다. exact allowlist 밖의 host·표면은 404이며 TLS/HTTP의 잘못된 authority는 해당 계층에서 거부한다.

## 호스트 × 경로 × 메서드

GET과 HEAD는 안전한 탐색이다. POST·PUT·PATCH·DELETE는 상태 변경으로 구분한다. OPTIONS는 명시된 CORS 대상·메서드·헤더만 허용하며 인증이나 세션을 발급하지 않는다. HTML·콘솔 표면의 TRACE·CONNECT 등 미지원 메서드는 405이며, registry·artifact는 기존 메서드 계약을 유지한다. `pass`는 해당 서비스의 기존 메서드·인증·상태 코드 계약을 그대로 적용한다는 뜻이며 200을 보장하지 않는다.

| 입력 호스트·경로 | GET / HEAD | 상태 변경 메서드 | OPTIONS |
|---|---|---|---|
| io의 지원 공개 경로 | 현재 페이지 제공, 정상은 200 | 정의된 공개 쓰기 API 외 405/404 | 명시된 공개 read 계약만 |
| www·net 별칭의 공개 경로 | 동일 경로·공개 query로 io에 301 | 405, `Allow: GET, HEAD` | 405 |
| io의 사용자·인증 경로 | 검증한 경로로 console에 307 | 405, 본문을 다른 호스트로 전달하지 않음 | 405 |
| 공개 호스트·별칭의 사용자 관리 API·SSO callback | 404 | 404 | 404 |
| console의 사용자 화면 | 유효 세션이면 200, 없으면 같은 console의 locale 로그인으로 307 | 페이지의 정의된 동작만, 그 외 405 | 정의된 대상만 |
| console의 로그인·가입·온보딩 | 기존 가입·인증 정책을 적용 | 명시된 same-origin API만 pass | 사용자 CORS allowlist만 |
| console의 사용자 API | 서버 라우트·세션·조직 인가 계약으로 pass | 동일한 서버 인가·CSRF·재인증으로 pass | 사용자 CORS allowlist만 |
| console의 공개 콘텐츠 경로 | io 정본으로 307 | 405 | 405 |
| app의 기존 사용자 화면·일반 인증 진입 | 안전한 목적지로 console에 307 | 일반 업무는 409 `migration_required`, 재시도 안내 | 일반 업무는 거부 |
| app의 제한된 복구 UI/API | 아래 호환 allowlist만 pass | 아래의 검증된 기존 복구 동작만 pass | 정확한 app origin만 |
| app의 기존 OIDC callback·SAML ACS | 유효한 기존 거래만 처리, 아니면 일반화된 401 | 기존 SAML ACS의 검증된 POST만 처리 | 거부 |
| app의 기존 결제 provider 복귀 | 원래 조직·주체·거래에 묶인 기존 callback만 처리, 자격 query를 console로 redirect하지 않음 | 이미 시작한 거래의 owner 전용 승인만 검증된 호환 경로에서 처리, 그 외 409 | 정확한 기존 origin만 |
| admin의 운영자 표면 | P3의 별도 인증·인가 계약, 구현 전 404 | P3의 별도 인증·인가·감사 계약, 구현 전 404 | 운영자 전용 allowlist, 구현 전 거부 |
| admin의 사용자 인증·조직 API | 404 | 404 | 404 |
| registry의 프로토콜 경로 | 기존 계약으로 pass | 기존 publish/login 등 정확한 계약으로 pass | 기존 계약 유지 |
| registry의 관리 UI/API (차단 접두사는 `infra/caddy/Caddyfile`의 `@management` 참조) | 404 | 404 | 404 |
| artifact의 허용된 서명 다운로드 | 기존 검증·Range 계약으로 pass | 404/405, 업로드 표면을 열지 않음 | 기존 계약 유지 |
| 각 서비스의 미지원 경로 | 404 | 404/405 | 거부 |

locale 정규화는 공개·사용자·운영자의 HTML 페이지에만 적용한다. API·정적 asset·registry·artifact 경로에는 적용하지 않는다. HTML의 `/`와 locale 없는 경로는 ko 기본값으로 한 번 정규화한다. ko/en/ja를 유지하며 이미 locale이 있으면 바꾸지 않는다. `console`의 locale root는 해당 locale dashboard로 이동한다. 공개 별칭·locale·인증 가드를 포함한 지원 탐색은 최대 네 번의 redirect 이내여야 하며, console→public→console 같은 host 순환을 허용하지 않는다. 실패 시 세션이나 요청 본문을 다른 host로 재전송하지 않는다.

현재 65개 page 패턴의 목표 host·소스 해시·안정 ID는 [routes.csv](routes.csv)에 있다. 별도 프로토콜·API·오류 경로는 이 표와 아래 검증 ID가 담당한다. route 파일 존재를 신규 host의 제공·인가 성공으로 세지 않는다. #586에서 추가한 `dashboard/packages/new`는 조직 생성과 분리된 패키지 준비 화면이며 선택 조직의 owner/admin만 허용한다. 기존 60개 행의 해시는 최초 계약 기준이고 새 행은 추가 시점 기준이다. 운영자 화면 네 행(R62~R65)은 2026-12-25에 `d23ce86`의 파일로 더했다. 화면별 확인 범위는 [수용 원장](../p4-validation/acceptance-ledger.md#화면-경로별-적용과-확인-범위)에 있다.

## app 호환 경로와 인증 거래

호환 모드에서 허용할 표면은 로그인·TOTP·기존 패스키 assertion·로그아웃, CSRF·현재 세션·capabilities 조회, 기존 초대·복구 링크의 안전한 진입, 기존 복구 요청/확인, 진행 중 OIDC callback·SAML ACS, 이미 시작한 결제 provider 거래의 복귀·승인이다. 정확한 API path·method·origin allowlist는 #583/#585에서 현재 서버 라우트와 맞춘다. 일반 조직·패키지·토큰·결제 관리 쓰기, 신규 가입, 새 app RP 패스키 발급은 허용 목록에 포함하지 않는다.

기존 메일 링크의 fragment는 서버로 오지 않는다. app의 GET/HEAD 이동은 허용된 목적지에 fragment를 새로 기록하지 않고 브라우저가 이어받도록 검증한다. 복구·초대의 `token` query는 받거나 새 `Location` query로 옮기지 않는다. 기존 페이지에 머문 사용자가 이미 작성한 POST는 허용된 복구 동작만 원래 host에서 검증하며, 다른 쓰기는 409로 새 콘솔에서 안전하게 다시 시작하도록 한다. 자동 재전송·자동 결제 재시도는 금지한다.

기존 패스키·세션을 새 host의 세션으로 복사하지 않는다. 새 console에서 비밀번호·허용된 SSO·검증된 복구로 재인증한 뒤 새 RP 키를 등록한다. 대체 인증이 없는 계정은 검증된 이관·복구 수단을 갖추기 전 전환 대상에 넣지 않는다. 필요한 이관 교환은 #583에서 주체·브라우저·목적 host에 묶인 단일 사용 거래로 설계하고, session token·원본 credential을 query에 넣지 않는다.

기존 키는 새 키 등록의 서버 성공과 재로그인 성공을 확인하기 전 지우지 않는다. 취소·브라우저 미지원·오프라인·분실·메일 실패는 기존 app 복구 경로로 돌아갈 수 있어야 한다. 서버가 새 키를 저장하지 못했는데 UI만 등록 완료로 표시해서는 안 된다. 운영자 콘솔의 RP·세션·복구는 별도다. 이메일 인증 메일과 비밀번호 재설정 메일은 v0.15.0부터 v0.19.8까지 발송되지 않았다. `e5caa64`에서 고쳤지만 2026-12-25 현재 배포하지 않았다. 운영 수신은 확인하지 않았다.

현재 SAML entity ID는 `REGISTRY_BASE_URL`이고 ACS는 `APP_ORIGIN`에서 만든다(`SAMLController.swift:8-14`). console 이관으로 ACS가 바뀌어도 entity ID와 Registry base를 임의로 바꾸지 않는다.

OIDC는 거래 생성 시의 조직·설정 revision·origin·redirect URI·브라우저 binding을 검증하고, callback을 새 host로 범용 redirect하지 않는다. SAML은 같은 기준에 ACS·entity ID·request ID·인증서 검증을 더한다. 기존 app 거래는 기존 app cookie로만 완료하거나 안전하게 실패해 console에서 새 거래를 시작한다. 새 IdP callback 등록과 구 거래 처리 여부를 확인하기 전 전환하지 않는다. 미완료·실패한 거래를 재사용하거나 폐기된 세션을 되살리지 않는다.

결제창의 success/fail URL은 현행 `BillingCheckout.tsx:50-51`에서 시작한 origin으로 만든다. 성공 화면은 조직 owner를 확인하고 `authKey`·`customerKey`를 주소창에서 제거한 뒤 승인 API를 호출한다(`BillingCheckout.tsx:67-80`). 기존 provider 복귀는 원래 host에서 처리하거나 자격을 버리고 안전하게 재시작한다. 원래 조직·주체·고객 키·미완료 거래의 binding과 재사용 거부를 검증하기 전 호환 승인 API를 열지 않는다. 이미 발급·청구·취소된 외부 효과를 확인하지 않고 새 host에서 승인·청구를 자동 재시도하지 않는다. #585의 거래 정합성과 실제 provider 검증은 #587 전환의 선행 조건이다.

## query·복귀·로그·캐시

- `next`는 외부 URL로 사용하지 않는다. 현행 로그인은 같은 locale의 invite만 이어주며 그 외는 dashboard로 돌아간다. 새 복귀 경로가 필요하면 고정된 route allowlist와 조직 인가를 함께 추가한다.
- 사용자 깊은 링크의 `org`는 UUID 형식·소속·리소스 소유권을 서버에서 확인한다. 현재 페이지의 비밀 아닌 필터는 기존 파서와 의미를 유지한다. 선택 메뉴·query·localStorage의 값은 권한 증거가 아니다.
- 초대·복구 token은 fragment→현재 페이지 메모리→명시적 확인 POST 순서로 처리한다. SSO의 code/state/RelayState, 결제 provider의 authKey/customerKey, 서명 다운로드 query는 해당 프로토콜의 원래 host·endpoint에서만 처리하며 범용 복귀 URL로 쓰지 않는다.
- 인증 API·recovery·callback·migration 응답과 오류는 no-store다. 인증 정보·개인 데이터가 있는 응답은 공유 캐시에 넣지 않는다. 복구·callback은 no-referrer를 적용한다. 익명 정적 로그인 껍데기의 캐시와 사용자 데이터의 캐시를 구분한다.
- 요청의 Authorization·Cookie·CSRF, 응답의 Set-Cookie, 민감 query·Location은 로그에 남기지 않는다. 현재 Caddy의 redaction을 유지하고 신규 host에도 동일하게 적용한다.
- Host와 Origin은 각각 검증한다. 임의 X-Forwarded-Host를 신뢰하지 않으며, 알려진 프록시와 설정된 host/origin만 사용한다. CORS allowlist를 세션 공유나 인가로 대신하지 않는다.
- canonical은 공개 io 정본을 가리킨다. console·admin·호환 app의 사용자/운영 업무는 noindex다. 현재 공개 문서·데모 패키지 등 개별 색인 정책을 host 변경으로 확대하지 않는다.

## 공통 조직·리소스·권한 결정표

| 항목 | 고정 원칙 | 현재 근거·구현 책임 |
|---|---|---|
| 사용자와 조직 | 사용자 계정은 전역, 조직 소속은 복수 Membership. 조직 UUID는 불변 키이며 slug는 표시·탐색용 | Membership의 복합 유일 조건. #584 |
| 리소스 소유권 | Team·package·token·subscription은 한 조직에 귀속. 요청 조직과 실제 소유 조직이 다르면 거부 | 각 store의 서버 조회. #584/#586/#585 |
| 역할 상한 | owner/admin/member의 기존 의미와 token scope 교집합을 유지 | `Permission.swift:30-48` |
| 복수 Team | 같은 조직·같은 리소스의 allow grant를 합집합으로 계산. Team 관리 권한은 조직 owner/admin이나 결제 권한으로 승격되지 않음 | 새 모델은 #586. 독립 Team 엔티티는 현재 확인되지 않음 |
| member의 패키지 접근 | 조직 역할의 상한 안에서 direct/Team package grant를 사용. 기존 사용자의 현재 접근은 확인한 호환 grant로 보존하고 migration으로 scope를 확대하지 않음 | #586이 기존 인가와 전후 대조. 새 리소스는 명시적 grant가 없는 한 deny |
| owner/admin의 상속 | 조직 내 일반 package 관리 권한을 상속하되 token·plan·활성 상태·보안 정책의 거부를 우회하지 않음 | 기존 역할 상한 보존. #586 |
| deny 우선 | 초기 package grant는 allow만 지원. 소속 없음·폐기·만료·다른 조직·token/plan 상한·보안 차단은 최종 거부이며 owner/admin도 우회하지 않음 | 별도 deny ACL을 임의 도입하지 않음. #586 |
| 좁은 도메인 권한 | 일반 role helper가 허용해도 실제 handler/store의 더 엄격한 조건을 통과해야 함 | 결제·SSO·미러의 owner 검사 보존 |
| 결제 조회·변경 | 해당 조직 owner만 허용. Team·조직 admin·다른 조직 owner는 자동 허용하지 않음 | `BillingController.swift:70-77,162-186`. #585 |
| SSO 설정 | 해당 조직 owner와 요금제 조건을 함께 확인 | `SSOController.swift:75-87`. #583/#586 |
| 마지막 owner | 마지막 유효 owner를 잃게 하는 탈퇴·강등·삭제를 원자적으로 막음 | #586에서 경합까지 검증 |
| 서비스 계정 | 조직 소유·명시적 package 범위·token 상한·독립 감사 actor. 발급자의 탈퇴가 소유 조직을 바꾸지 않음 | #586. 운영자 세션으로 가장하지 않음 |
| 서비스 운영자 | 별도 운영자 identity/grant로만 접근. 조직 역할을 근거로 플랫폼 권한이나 고객 데이터 권한을 주지 않음 | P3 #590~#595 |

최종 package 허용 조건은 활성 주체·같은 조직의 소속·조직 역할 상한·리소스 grant·token 상한(토큰 요청일 때)·해당 plan/보안 정책을 모두 만족하는 것이다. 캐시된 UI 역할은 이 조건을 대신하지 않는다. 권한 회수 후 진행 중 폼·새 탭·직접 URL·토큰 요청도 서버가 다시 판정한다. Team 합집합은 다른 조직의 grant와 결합하지 않는다.

## API·데이터·클라이언트 영향

| 면 | 영향 | 책임 |
|---|---|---|
| API·DTO·OpenAPI | #581은 라우트·인가 계약만 추가. 신규 endpoint·응답·스키마 구현은 없음 | #583/#584/#586/#585에서 생성 타입·호출부와 함께 검증 |
| DB | 기존 UUID·키·세션·토큰·구독을 보존. RP/거래 메타데이터와 Team/grant migration이 필요하면 verified legacy 설정으로만 backfill | #583/#586. 현재 APP_ORIGIN 값으로 과거 RP를 추정하지 않음 |
| 웹 | urls·middleware·Next rewrite·인증/SSO 복귀·회원/조직 선택·canonical/robots·에러/빈 상태에 영향 | #582~#587. 현행 DS·3언어·2테마 유지 |
| 빌드·인프라 | NEXT_PUBLIC 상수는 빌드 시 고정. API_INTERNAL_URL rewrite도 빌드 산출물과 대조. Caddy·DNS·TLS·env·health를 함께 준비 | #582. runtime env만 바꾸어 전환하지 않음 |
| 메일·외부 IdP | 새 메일 origin, 기존 링크, IdP callback·ACS 등록·설정 revision과 실제 전달에 영향 | #583. 실 메일·IdP 성공 증거 별도 |
| CLI·MCP·skills | registry/artifact와 native SwiftPM 인증 계약은 그대로. 콘솔 안내 URL·문서만 영향 | P4 #603~#605에서 실제 계약 대조 |
| tests·fixture | host·method·origin·동일/다른 조직·auth 거래·query/fragment·오류/복귀 사례를 추가 | 아래 ID와 #587 |
| 운영·배포 | 검증한 동일 산출물의 순서 있는 전환·관측·회수·복구. DNS/키를 지워 되돌리지 않음 | #582/#587 및 #125/#606 |

## 관측·검증 ID와 증거 경계

| 안정 ID | 입력·예상 결과 | 현재 실행·책임 |
|---|---|---|
| P2-A-OBS-DNS | 8개 host의 A/AAAA/CNAME, status·개수·해시 | dig 9.10.6, 자동24조회. console/admin NXDOMAIN. 원시 주소 미보존 |
| P2-A-OBS-HTTP | 13개 무인증 HEAD, TLS 검사·상태·안전한 Location | curl 8.23.0, 자동13조회. redirect를 따라가지 않은 1-hop 관찰 |
| P2-A-OBS-INVITE-ANONYMOUS | 합성 fragment의 기존 app invite→login, next=같은 locale invite·fragment 유지 | Playwright MCP 격리 context에서 관찰. 상태 변경 요청 차단, 제출0 |
| P2-A-OBS-RECOVERY | reset/verify의 합성 fragment 제거·capability 이후 명시적 확인 UI | 실제 운영의 읽기 전용 관찰. 메일 발송·token 확인 POST·계정 변경은 미실행 |
| P2-A-HOST-01 | 공개·별칭·console·admin·old app·registry·artifact × path × method·Origin·오류 | 이 문서의 목표 계약. 격리 실행은 [수용 원장](../p4-validation/acceptance-ledger.md#587-호스트-시험-id)에 있다. console·admin 호스트의 운영 확인은 남아 있다 |
| P2-A-FRAGMENT-01 | locale/query/fragment·로그·Referrer·뒤로가기·외부 next·encoded/중복/긴 입력 | #583/#587. 합성 값만 사용, 실제 capability를 로그에 남기지 않음 |
| P2-A-PASSKEY-01 | old/new RP, 새 키 등록·재로그인·취소·실패·유일 키 계정 복구 | #583/#587. 현재 relatedOrigins=true는 capability 관찰만이며 이관 성공 증거가 아님 |
| P2-A-SSO-01 | old/new OIDC/SAML 거래·binding·revision·만료·재사용·ACS·장애·안전한 복귀 | #583/#587. provider 등록과 실제 IdP 검증 별도 |
| P2-A-BILLING-01 | old/new provider 복귀·org/customer/owner binding·자격 query 제거·중복 승인/청구 거부·불명확한 외부 결과의 복귀 | #585/#587. 실제 결제는 승인된 #124 자원만 사용하며 단순 host 변경으로 재시도하지 않음 |
| P2-A-AUTHZ-01 | 두 조직·복수 Team·리소스·owner/admin/member·좁은 token·권한 회수·마지막 owner | 격리 실행은 [수용 원장](../p4-validation/acceptance-ledger.md#587-호스트-시험-id)의 고위험 조합 표에 있다. 표의 미확인 칸은 남아 있다 |
| P2-A-INVARIANT-01 | registry/artifact의 Host/path/서명 query·checksum·Range·SwiftPM 동작 불변 | 코드 해시 기준 보존. #587/#599에서 실행 회귀 필요 |

현재 관찰은 개발 코드 SHA의 운영 배포를 입증하지 않는다. 기준 SHA의 기존 CI9개 job 성공은 기존 구현의 기준선이며 신규 호스트 전환 테스트로 세지 않는다. 세부 관찰 원장 `581-host-observation.json`, `581-browser-journeys.json`과 격리 context 회수 기록은 로컬 실행 원장에 보존하고 GitHub #581에 요약한다. 초기 UI 로딩 관찰과 capability 응답을 기다린 최종 관찰도 구분한다.

## 전환·중단·되돌림

1. **준비:** 새 host의 DNS/TLS·정적 산출물·API/Origin allowlist를 격리 검증한다. app의 기존 세션·키·IdP 등록·메일 경로를 보존한다. 실제 권한·자격이 없으면 이를 만들어내지 않고 전환을 멈춘다.
2. **호환:** 검증한 대상부터 console을 정본으로 안내하고 app의 제한된 복구를 유지한다. 기존 조직·구독·리소스 ID를 바꾸지 않는다. 계정별 대체 인증과 새 RP 재등록을 확인한다.
3. **관측:** 로그인/복구 실패·redirect loop·DNS/TLS/health 오류·교차 조직 거부·결제 이상을 검증한다. 운영 담당은 #582, 권한/감사는 P3, 경보·복구는 #606에서 연결한다.
4. **중단:** 유효 사용자 잠금, 교차 조직 데이터/쓰기, 권한 확대, 오과금, 서명 다운로드 회귀, 원인 불명 인증 실패가 생기면 승급과 확대를 중단한다. UI의 예외 처리로 숨기지 않는다.
5. **되돌림:** 검증된 이전 web/edge/config 조합과 호환 경로로 되돌린다. 폐기된 세션·소비된 거래·취소 결제·철회된 grant는 복원하지 않는다. 새 키·새 거래 이후 구버전이 이를 이해하지 못하면 파괴적 schema rollback 대신 호환 버전 또는 forward fix를 사용한다.

app 복구 경로의 종료는 대상 계정의 복구·재등록과 실제 운영 관측을 확인한 별도 단계다. 종료를 가정해 DNS·기존 키를 먼저 지우지 않는다. 실제 main 승급·태그·배포는 AGENTS의 정확한 CI·사용자 확인·운영 절차를 따른다.

## 근거와 관련 이슈

코드: `web/lib/urls.ts`, `web/middleware.ts`, `web/next.config.ts`, `SessionCookie.swift`, `PasskeyController.swift`, `AccountActionDelivery.swift`, `InvitationController.swift`, `SSOController.swift`, `SAMLController.swift`, `Membership.swift`, `Permission.swift`, `BillingController.swift`, `infra/caddy/Caddyfile`의 기준 SHA 원문을 대조했다. public 관리 API 노출 후보는 현행 Next rewrite의 host 제한으로 반증했다.

1차 자료: [WebAuthn 3](https://www.w3.org/TR/webauthn-3/), [OIDC Core](https://openid.net/specs/openid-connect-core-1_0.html#AuthRequest), [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html), [Caddy redir](https://caddyserver.com/docs/caddyfile/directives/redir), [Next redirect](https://github.com/vercel/next.js/blob/canary/docs/01-app/03-api-reference/04-functions/redirect.mdx), [Next self-hosting](https://github.com/vercel/next.js/blob/canary/docs/01-app/02-guides/self-hosting.mdx). Apple의 Sosumi/Xcode Documentation 자료는 native RP/associated-domain 참고이며 웹 실행 증거와 구분한다.

P0/P1의 최종 ZIP·디자인 수용은 #563/#571/#223, 문서·법무·오류 화면은 #237의 근거를 재사용한다. #124는 결제 테스트 게이트웨이 확보·검증, #125는 실제 DNS/TLS·기동 증거이므로 이 문서나 HEAD 관찰로 닫지 않는다. #77의 실제 미러 API 연동은 재개된 상태로 #606 전에 검증한다. 관련 링크는 선행 의존을 뜻하지 않으며 실행 순서는 A→B/C→D→F→E→G다.
