# 호스트·인증 수단·조직·역할 조합표 (#587)

기준 코드: `23c27ff`(v0.19.5 태그). 담당은 [#587](https://github.com/object-so/swiftregistry-io/issues/587)이고, 상위 계약은 [호스트 계약](host-contract.md)과 [Team·패키지 권한 계약](team-rbac-contract.md)이다. 운영자 역할별 동작과 콘솔 메뉴는 [운영자 역할·동작 표와 콘솔 메뉴별 API 분류](../p3-auth/operator-role-action-menu-api.md)가 다룬다. 이 문서는 2026-12-19에 소스와 이슈 코멘트를 읽어 작성했고, 같은 날 반증 관점에서 다시 검증한 결과를 2절과 3절에 반영했다.

- v0.19.6은 2026-12-24에 배포했다([s18 계획](../s18-closeout/plan.md) 5단계). 운영 registry의 `/healthz`는 2026-12-25 00:33(UTC)에 0.19.8을 반환했다. v0.19.8은 2026-12-25 00:24(UTC)에 배포를 마쳤고 스모크 26건이 통과했다.
- 2026-12-25에 2.2.1절(조직 수별 조합)을 추가하고 N4와 N6을 `e7b5bbf`, `bf4736d`에 맞게 고쳤다. 이때 읽은 코드는 `d23ce86`이고 시험을 직접 실행하지 않았다. 같은 날 `bb11091` 위의 작업 트리에서 실행한 강등 시험과 이전 호스트 되돌림 결과를 N4, N10과 4절에 더했다. 실행 조건은 [수용 원장](../p4-validation/acceptance-ledger.md#bb11091-작업-트리-실행)에 있다. 강등 시험은 `0b208ee`와 `d4b3647`로 커밋했고 [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400)에서 통과했다. 이전 호스트 되돌림은 로컬 실행이며 CI 결과가 없다.
- **테스트는 이름과 위치만 확인했고 실행하지 않았다.** 따라서 "테스트" 열은 "이 이름의 테스트가 이 위치에 있다"는 뜻이며, 기준 커밋에서 통과한다는 뜻이 아니다. 본문을 직접 읽은 테스트는 "(본문 대조)"로 표시했다.
- 네트워크 요청, 빌드, 운영 호스트 조회도 하지 않았다. 운영 응답에 관한 내용은 이슈 코멘트를 인용한 것이다. 위 `/healthz` 값만 예외이며 [2026-12-25 공개 읽기](../p4-validation/acceptance-ledger.md#2026-12-25-운영-공개-읽기-재확인)에서 옮겼다.
- 이슈 코멘트는 `C-<id>`로 줄여 쓴다. 전체 주소는 `https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-<id>`이다.
- 서버 경로는 `server/Sources/RegistryAPI/`를, 서버 테스트 경로는 `server/Tests/`를 생략하고 적으며, 디렉터리를 적지 않은 테스트 파일은 `server/Tests/RegistryAPITests/` 아래에 있다. 그 밖의 경로는 저장소 루트 기준이다.
- 2.3절의 `C1`~`C12`와 2.4절의 `D1`~`D9`는 이 문서의 행 ID이다. 운영자 문서의 결함 번호 C1~C4와는 다른 것이므로, 다른 문서에서 인용할 때에는 "조합표 2.3절 C3"처럼 절을 함께 적는다.

## 1. 수용 기준과 확인된 근거

2026-12-27 [현행 호스트 유지 결정](infra-transition.md#현행-호스트-유지-결정)에 따라 app을 계속 쓴다.
전환 일정과 종료 시각은 없다. 아래 전환 조합은 향후 검증 범위로 남긴다. 현재 호스트에서 운영자 경로를 노출하지 않는다.

### 1.1 #587 수용 기준 9개의 현재 상태

이슈 본문(https://github.com/object-so/swiftregistry-io/issues/587)의 체크 상태를 그대로 옮겼다. 상위 이슈는 #580이고, #580에서는 #581, #582, #583, #584, #586이 닫혔으며 #585와 #587이 열려 있다.

| 번호 | 수용 기준 요지 | 본문 체크 | 확인된 근거 | 남은 일 |
|---|---|---|---|---|
| 1 | 호스트(io, www, .net, app, console, admin, registry, artifact) × 인증 상태 × 조직 0/1/many × 사용자 역할과 서비스 운영자의 유효 조합, 비적용 이유 | 미체크 | 초기 원장은 C-6859992375에 있다. 비인증 호스트 경계 표는 C-7478345844에 있다. | 인증 수단 축과 강제 코드 위치를 연결한 표가 없었다. 이 문서의 2절이 그 표이다. 조직 0개, 1개, 여러 개의 조합과 비적용 이유는 2.2.1절에 있다. |
| 2 | 기본 경로 전수와 고위험 교차 조합의 안정 fixture, 예상 redirect/deny/serve, cookie, 캐시, 감사, 결제 결과 | 미체크 | app 24경로×3언어 72건의 307은 C-7524784340에 있다. 권한 행별 실행 근거는 C-7141608932에 있다. | 로그인 후 조직 0/1/many와 역할별 화면은 `e7b5bbf`의 모의 API E2E가 다룬다(N4). 강등 직후의 화면과 뒤로 가기는 `0b208ee`와 `d4b3647`의 시험이 다룬다(N10). 운영 로그인 뒤의 화면은 확인하지 않았다. 고위험 사례별 기대값은 [수용 원장](../p4-validation/acceptance-ledger.md#587-고위험-사례)에 모았고, 3절의 목록이 남은 조합이다. |
| 3 | 패스키 분실, IdP 실패, 메일 지연, 일부 DNS 반영, 구/신 버전 혼재, 중간 권한 회수, 결제 webhook 지연 시나리오 검증 | 미체크 | 격리 실증은 C-7192128024, C-7206105794, C-7206204574, C-7505238898, C-7517367997, C-7526269939에 있다. | 실제 IdP, 외부 메일, 실제 DNS에서의 실행이 남아 있다. 4.1절에 시나리오별로 나누었다. |
| 4 | 롤백 시 복구 가능/불가 항목과 운영 절차 명시 | 체크 | `docs/p2-host-org/infra-transition.md:65-76`, C-7523457223, C-7505718353 | 없음(문서 기준). |
| 5 | registry/artifact 계약 불변, 교차 조직 누출 0, 인가 우회 0, 새 오과금 0, 핵심 복구 성공을 필수 gate로 둠 | 미체크 | 엣지 230건은 C-7456133961에, 운영 스크립트 288/290건은 C-7285751941에 있다. | gate 정의 문서와 운영 실행 결과가 필요하다. 3절 N1 항목이 "registry 계약"과 직접 관련된다. |
| 6 | 주요 결정을 별도 이슈로 등록 | 미체크 | [#646](https://github.com/object-so/swiftregistry-io/issues/646) 전환 연기, [#647](https://github.com/object-so/swiftregistry-io/issues/647) app 유지, [#627](https://github.com/object-so/swiftregistry-io/issues/627) 환경 파일 운영 전환 보류, [#648](https://github.com/object-so/swiftregistry-io/issues/648) 현행 연락 체계 유지 | 네 결정을 [전환 계획](infra-transition.md#현행-호스트-유지-결정)에 반영했다. 전환 재개와 운영 실증은 보류한다. |
| 7 | fixture 준비, 실행, 정리 명령과 통제 가능한 clock/event | 미체크 | `scripts/test-host-migration-edge.py`, C-7192128024. 명령과 플래그는 [수용 원장](../p4-validation/acceptance-ledger.md#fixture-준비-실행-정리)에, 지연과 역전의 통제 방법은 [사건 통제 표](../p4-validation/acceptance-ledger.md#사건-순서와-지연의-통제)에 모았다. | `HostMigrationBrowserFixtureTests`와 `RecoveryBrowserFixture`는 CI에서 skip된다고 C-7141564551이 적고 있다. 격리 실행의 컨테이너, 볼륨, 네트워크를 지우는 명령은 [정리 명령](infra-transition.md#격리-fixture의-정리-명령)에 있다. 2026-12-25에 임시 스크립트의 fixture로 실행해 0건을 확인했고, 두 저장소 fixture로는 실행하지 않았다. 인증서는 실행 디렉터리와 함께 지운다. |
| 8 | rollback 3단계 분리 | 체크 | C-7456133961 | 없음(문서 기준). |
| 9 | 운영 신호, 경보, 중단 판단 담당 역할과 P3/P4 인계 URL | 미체크 | `docs/p2-host-org/infra-transition.md`의 역할 분리와 #593, #595, #606 인계 | 신호와 기존 담당 역할은 [수용 원장](../p4-validation/acceptance-ledger.md#회귀-신호와-중단-역할)에 모았다. 기존 연락 체계를 유지한다. 전환을 다시 검토할 때 중단 권한자·대리자와 실제 경보 수신을 확인한다. |

이슈 코멘트에서 반복해서 "미완료"로 적힌 항목은 다음과 같다: console과 admin의 공개 DNS가 NXDOMAIN인 점, 로그인 후 조직 0/1/many와 역할별 화면, 운영자 전용 호스트, 실제 IdP와 외부 메일, 운영 전환과 롤백, #627의 운영 보관소와 역할과 키 승인(C-7524784340, C-7598739839, C-7598785492). 이 가운데 조직 수와 역할별 화면은 2026-12-25 기준으로 모의 API E2E가 있고(N4), 운영 로그인 확인만 남았다.

### 1.2 저장소에 이미 있는 조합표

| 경로 | 다루는 축 | 이 문서와의 관계 |
|---|---|---|
| `docs/p2-host-org/host-contract.md:13-22` | 호스트 소유권 | 그대로 사용한다. |
| `docs/p2-host-org/host-contract.md:32-51` | 호스트 × 경로 × 메서드 | 그대로 사용한다. 49행 "registry의 관리 UI/API는 404"는 기준 커밋의 엣지 구성과 어긋나며, 3절 N1에 적었다. |
| `docs/p2-host-org/host-contract.md:85-99` | 공통 조직, 리소스, 권한 결정표 | 그대로 사용한다. |
| `docs/p2-host-org/team-rbac-contract.md:44-55` | 인가 결정표 | 그대로 사용한다. |
| `docs/p2-host-org/team-rbac-contract.md:123-138` | 필수 거부와 경합 검증 ID F01~F14 | 그대로 사용한다. 이 문서의 2.2절 행과 F ID를 일대일로 연결하는 작업은 하지 않았다. |
| `docs/p2-host-org/infra-transition.md:65-76` | 전환 단계별 복귀 | 4.2절이 인용한다. |
| `docs/p2-host-org/auth-migration.md:20-25, 58-61` | 쿠키 속성과 호스트 이관 중 인증 거래 | 표 머리와 일부 행만 확인했고 본문 전체는 읽지 않았다. |
| `docs/p2-host-org/routes.csv` | page 경로 65개 | 운영자 화면 4개를 2026-12-25에 더했다. 행별 적용 여부와 확인한 언어, 테마, 폭은 [수용 원장](../p4-validation/acceptance-ledger.md#화면-경로별-적용과-확인-범위)에 있다. |
| `docs/p3-auth/operator-authorization.md:5-17` | 운영자 동작 × 허용 역할 | 2.4절이 인용한다. |
| `docs/p3-auth/operator-authentication.md`, `operator-console.md` | 운영자 인증 API와 화면 | 그대로 사용한다. 운영자 경로 수와 화면 섹션은 2026-12-19에 기준 커밋의 코드에 맞게 고쳤다. |
| `intent/` | 미확인 | 표 머리 검색의 상위 40건 안에서 `intent/` 문서는 나오지 않았다. 전체를 확인하지는 못했다. |

기존 문서에 없어서 이 문서가 보충하는 부분은 두 가지이다. 첫째는 **인증 수단 축**(세션 쿠키, 운영자 쿠키, 토큰 종류)이다. 둘째는 각 판정을 **강제하는 코드 위치와 테스트 이름**을 연결한 열이다.

## 2. 조합표

### 2.0 호스트 이름과 구현의 대응

호스트 분리는 세 계층에서 강제된다. 엣지는 `infra/caddy/Caddyfile`과 `infra/caddy/hosts/*.caddy`이고, 웹은 `web/middleware.ts`와 `web/next.config.ts`이며, 서버는 Vapor 미들웨어이다.

**서버는 고객 관리 API에 대해 자체 호스트 검사를 하지 않는다.** 전역 미들웨어에는 운영자 영역(`Auth/OperatorConfiguration.swift:33-57`)과 legacy 호스트(`Auth/DashboardOriginConfiguration.swift:35-56`)에 대한 검사만 있다. 고객 관리 API의 호스트 분리는 엣지, Next rewrite의 host 조건, host-only 쿠키에 의존한다.

| 이슈의 호스트 | Caddy 블록 | 활성 조건 | 비고 |
|---|---|---|---|
| io(공개) | `{$PUBLIC_HOST}`, `Caddyfile:122-126` | 항상 | 모든 요청이 web으로 간다. |
| www, .net(별칭) | `(alias_to_public)`, `Caddyfile:105-119` | 항상 | 이 스니펫을 가져오는 호스트 변수 이름은 확인하지 않았다. |
| app 또는 console(관리 주 호스트) | `{$APP_HOST}`, `Caddyfile:131-145` | 항상 | `/api/*`는 api로 가고 `/api/healthz`는 제외된다. 전환 뒤에는 console이 이 블록의 호스트가 된다. |
| app(전환 뒤의 이전 호스트) | `{$LEGACY_APP_HOST}`, `hosts/split.caddy:2-71` | split 프로필 | 기본 프로필은 disabled이다(`Caddyfile:148`). |
| admin | `{$ADMIN_HOST}`, `hosts/split.caddy:74-110` | split 프로필 | prepare 프로필에서는 404이다(`hosts/prepare.caddy`). |
| registry | `{$REGISTRY_HOST}`, `Caddyfile:188-256` | 항상 | 기준 커밋에서는 관리 접두사 5종을 404로 막는다(237-238행). 아래의 "registry 호스트의 관리 API 차단 목록"을 함께 본다. |
| artifact | `{$ARTIFACT_HOST}`, `Caddyfile:151-184` | 항상 | GET과 HEAD의 `/{bucket}/*`만 허용한다. |

운영에서 console과 admin의 공개 DNS는 v0.19.3 시점에 NXDOMAIN이었다(C-7598739839). 따라서 아래 표에서 legacy와 admin 행은 운영 기준으로는 "해당 없음(프로필 비활성)"이고, 판정은 프로필을 켰을 때의 구현 기준이다.

**registry 호스트의 관리 API 차단 목록.** 기준 커밋 `23c27ff`와 v0.19.5 태그의 `@management` 매처는 `/api/auth`, `/api/tokens`, `/api/orgs`, `/api/integrations`, `/api/status/incidents`의 5개 접두사만 나열한다(`infra/caddy/Caddyfile:237`). 브랜치 `fix/587-registry-management-prefixes`의 커밋 `7f880b4`(2026-12-19)가 이 목록을 11개 접두사로 늘렸다. 추가된 접두사는 `/api/account`, `/api/sso`, `/api/invitations`, `/api/billing`, `/api/operator`, `/api/signing`이며, 각 접두사의 루트와 하위 경로를 모두 404로 막는다(커밋 `7f880b4`의 `infra/caddy/Caddyfile:232-233`). `/api/publish/trusted/.../exchange`는 registry 주소로 발급하는 신뢰 발행 경로이므로 통과시킨다. **이 커밋은 v0.19.6에 담겨 2026-12-24에 운영에 배포됐다.** 배포 뒤 registry 호스트의 `/api/account`를 포함한 관리 API 8개 경로가 404를 돌려주는 것을 확인했다. 아래 표의 줄 번호와 판정은 조사 당시의 5개 접두사 상태를 기준으로 적었다.

### 2.1 호스트 × 인증 수단 도달성

"엣지 fixture"는 `scripts/test-host-migration-edge.py`를 뜻한다. **이 fixture의 upstream은 합성 서버이므로, 엣지가 요청을 어디로 보내는지만 증명하고 서버가 실제로 거부하는지는 증명하지 않는다**(C-6861990615).

| ID | 호스트 | 인증 수단 | 판정 | 강제 위치 | 테스트 |
|---|---|---|---|---|---|
| A1 | 공개(io) | 모든 수단 | 관리 화면은 해당 없음. app 세그먼트는 관리 호스트로 redirect되고 `/api/*` rewrite는 없다. | `web/middleware.ts:58-77`, `web/next.config.ts:49-58` | `web/middleware.test.ts` 24행의 describe(app 세그먼트 호스트 게이팅); 운영 관측 C-7478345844 |
| A2 | 별칭(www, .net) | 모든 수단 | 거부. 관리 API는 404, 민감 query는 400, GET과 HEAD가 아니면 405, 그 외는 301이다. | `infra/caddy/Caddyfile:105-119` | 엣지 fixture `alias-get`, `alias-post`, `alias-api`, `alias-query` |
| A3 | 관리 주 호스트 | 세션 쿠키 `swr_session` + CSRF | 허용. 조직과 역할 판정은 2.2절을 따른다. | `Auth/SessionGuard.swift:14-22`, `Auth/DashboardCSRF.swift:9-17` | `RegistryAPITests/AuthRouteTests.swift:462 testMeWithoutCookieReturns401`, `CSRFGuardTests.swift:6 testSessionWriteWithoutCSRFIsRejectedBeforeHandler` |
| A4 | 관리 주 호스트 | 운영자 쿠키만 | 거부(401). `SessionGuard`는 운영자 쿠키를 읽지 않는다. | `Auth/SessionGuard.swift:14-16` | `OperatorSessionGuardTests.swift:6 testOperatorCookieCannotAuthenticateCustomerRoutes` |
| A5 | 관리 주 호스트 | `/api/operator/*` 요청(쿠키 없음, 전달 호스트 헤더 위조, 유효한 운영자 쿠키 포함) | 거부(403). `ADMIN_ORIGIN`이 없으면 운영자 라우트 자체가 등록되지 않는다. Host 판정은 설정된 admin 호스트와의 정확한 일치이므로 registry와 공개 호스트도 같은 분기로 거부된다. | 세 겹이다. 전역 미들웨어 `Auth/OperatorConfiguration.swift:27-31, 41-49`, 경로 묶음의 `OperatorHostGuard`(`Auth/OperatorAuthController.swift:12`, `Auth/OperatorSecurityBoundary.swift:56-66`), 세션 가드 `Auth/OperatorSessionGuard.swift:22-25` | `OperatorHostBoundaryTests.swift:6 testAdminHostCannotReachCustomerAndCustomerPreflightCannotOpenOperatorAPI`(41-43행), `OperatorSessionGuardTests.swift:57 testCustomerCookieAndForwardedHostCannotEnterOperatorHandler`(77-79행), `OperatorPersistenceDBTests.swift:744 testSensitiveActionsRejectMissingBindingAndInvalidRequestBoundaries`(본문 대조. 유효한 최고운영자 세션에서 Host만 관리 호스트로 바꾼 요청이 열한 개 동작의 챌린지 발급과 완료에서 403이다) |
| A6 | 관리 주 호스트 | 레지스트리 토큰 Bearer | `/api/tokens`는 `org:admin` scope의 Bearer만 허용하고 Basic은 거부한다. 미러 경로는 `mirror:admin` Bearer를 허용한다. | `Tokens/TokenController.swift:14`, `Publish/AuthGuard.swift:32-58`, `Mirrors/MirrorAuthentication.swift:7-19` | `TokenRouteTests.swift:342 testBasicAdminTokenIsRejectedWhileBearerCanListTokens`, `ObservationDBTests.swift:484 testMirrorAdminBearerCreatesAndRejectsOtherOrgAndMissingScope` |
| A7 | 이전 app(legacy) | 세션 쿠키 | 읽기와 확인 allowlist만 허용. 그 외 API는 409 `migration_required`, GET과 HEAD 탐색은 관리 주 호스트로 307이다. | `infra/caddy/hosts/split.caddy:21-33, 63-67`, `Auth/DashboardOrigins.swift:60-73, 89-97`, `Auth/DashboardOriginConfiguration.swift:35-56`, `web/middleware.ts:64-67` | `DashboardHostMigrationTests.swift:5 testLegacyOriginCannotUseThePrimaryHostToBypassRecoveryRestrictions`, `:62 testLegacyBoundaryDoesNotGrantBusinessWritesOrNewPasskeys`, `DashboardOriginsTests.swift:65 legacyAPIRoutesAreLimitedToRecoveryAndExistingCallbacks`, 엣지 fixture `legacy-*`, `web/lib/host-migration.test.ts` 11행 describe "bounded legacy login surface" |
| A8 | 이전 app(legacy) | 결제 승인, SSO 시작, 소셜 로그인 시작 | 거부 또는 관리 주 호스트로 이동. 새 발급과 과금이 일어나지 않는다. | `infra/caddy/hosts/split.caddy:29, 43` | `TossBillingDBTests.swift:1348 testLegacyAuthorizationEndpointFailsClosedWithoutIssuingOrCharging`, `SSODBTests.swift:173 testNewSSOContextRejectsAnotherHostButPreservesAnOldHostCallback`, `SocialLoginDBTests.swift:314 testStartRequiresCSRFAndRejectsRetiringHost`, 엣지 fixture `legacy-new-sso-start`, `legacy-sso-post-denied` |
| A9 | admin | 운영자 쿠키 + 운영자 CSRF | allowlist 경로만 허용. 역할 판정은 2.4절을 따른다. | `infra/caddy/hosts/split.caddy:83-108`, `Auth/OperatorSessionGuard.swift:23-37`, `web/app/[locale]/(operator)/layout.tsx:15`, `web/lib/operator-host.ts:1-17`. 운영자 경로 묶음에는 `OperatorHostGuard`가 먼저 적용된다(`Auth/OperatorAuthController.swift:12`). | `OperatorSessionGuardTests.swift:28 testAuthCollectionIssuesOnlyOperatorCSRFAndRejectsCustomerMeAndOptions`, `OperatorPersistenceDBTests.swift:744 testSensitiveActionsRejectMissingBindingAndInvalidRequestBoundaries`(본문 대조. CSRF 누락, 다른 Host, 다른 Origin이 403이다), 엣지 fixture `admin-api-*`, `web/lib/operator-host.test.ts:6, 16, 23, 31` |
| A10 | admin | 고객 세션 쿠키, 고객 CSRF | 거부. 운영자 핸들러는 401 또는 403이고, 고객 경로는 404이다. | `Auth/OperatorSessionGuard.swift:26-32`, `Auth/OperatorConfiguration.swift:45-46`, `Auth/OperatorSecurityBoundary.swift:31-54` | `OperatorSessionGuardTests.swift:57`(74-76행, 83-87행), `OperatorHostBoundaryTests.swift:6`(18-21행, 29-32행), `OperatorCSRFTests.swift:16 customerAndOperatorCSRFAudiencesCannotBeExchanged`, 엣지 fixture `admin-unrelated-*`, `admin-user-login-denied` |
| A11 | admin | 레지스트리 토큰 Bearer | 운영자 인증으로 쓸 수 없다. 운영자 경로의 요청 한도는 Bearer 권한과 분리되어 있다. | 강제 위치 미확인(테스트 이름만 확인) | `OperatorHostBoundaryTests.swift:51 testOperatorBudgetsAreSeparateAndCannotBorrowBearerAuthority` |
| A12 | admin | 설정 자체 | admin 호스트가 관리, 이전, registry, 공개 호스트와 같으면 구성이 실패한다. | `Auth/OperatorConfiguration.swift:5-18`, `web/lib/operator-host.ts:8-12` | `OperatorHostBoundaryTests.swift:73 testExplicitConfigurationCannotShareACustomerRegistryOrPublicHostname` |
| A13 | registry | 레지스트리 토큰(Bearer, publish는 Basic password 포함) | 허용. scope와 조직 판정은 2.3절을 따른다. | `infra/caddy/Caddyfile:253`, `Publish/AuthGuard.swift:32-58`, `Read/ReadIdentityMiddleware.swift:29-52` | `ReadAuthorizationRouteTests.swift:123 testOwnerOrgTokenReadsPrivate200` |
| A14 | registry | 세션 쿠키 | 해당 없음. 읽기 경로에는 세션 쿠키로 신원을 얻는 경로가 없고, 관리 접두사는 엣지가 404로 막는다(기준 커밋 5종, v0.19.6의 `7f880b4`부터 11종). | `Read/ReadIdentityMiddleware.swift:12-14`(주석), `infra/caddy/Caddyfile:237-238` | 엣지 fixture `registry-management`, `scripts/smoke-prod.sh:210, 214` |
| A15 | registry | 목록 밖의 `/api/*` 경로 | **기준 커밋에서는 엣지를 통과해 api에 도달한다.** v0.19.6의 `7f880b4`부터 관리 접두사 11종을 404로 막는다. 3절 N1을 본다. | `infra/caddy/Caddyfile:237, 253` | 엣지 fixture `registry-api-scope-edge-only`(통과를 확인하는 fixture이다) |
| A16 | artifact | 모든 수단 | GET과 HEAD의 `/{bucket}/*`만 허용. `Authorization` 헤더는 upstream으로 넘기지 않는다. 그 외는 404이다. | `infra/caddy/Caddyfile:151-184`(177행) | 엣지 fixture `artifact`, `artifact-post`, `scripts/smoke-prod.sh:134` |
| A17 | console 준비 호스트, admin(prepare 프로필) | 모든 수단 | 거부(no-store 404). | `infra/caddy/hosts/prepare.caddy` | 엣지 fixture `prepare-*` |
| A18 | 모든 호스트 | 전달 호스트 헤더 위조 | 권한의 근거로 쓰지 않는다. | `Auth/OperatorOrigin.swift:25-31` | `DashboardHostMigrationTests.swift:95 testPasskeyAndOIDCUseTheConfiguredRequestHostWithoutForwardedHostTrust`, 엣지 fixture `forwarded-host` |

### 2.2 관리 호스트 안의 조직 관계 × 역할 × 동작군

인증 수단은 세션 쿠키와 CSRF이다. 역할은 `owner`, `admin`, `member`이고, "비소속"은 그 조직에 멤버십이 없는 로그인 사용자를 뜻한다. 교차 조직과 비소속은 403이 아니라 404로 응답해 리소스의 존재를 드러내지 않는다.

세션의 역할은 **요청마다 DB에서 다시 읽는다**(`Auth/FluentSessionStore.swift:60-63`). 따라서 강등과 제거는 세션을 다시 발급하지 않아도 다음 요청부터 반영된다.

| ID | 동작군 | owner | admin | member | 비소속, 교차 조직 | 무세션 | 강제 위치 | 테스트 |
|---|---|---|---|---|---|---|---|---|
| B1 | 조직 scope, 패키지 목록 조회 | 허용 | 허용 | 허용 | 거부(404) | 거부(401) | `Orgs/FluentOrgStore.swift:137-143, 152-158, 168-176` | `OrgRouteTests.swift:412 testForeignOrgReturns404Not403`, `:448 testForeignOrgPackagesReturns404Not403`, `:693 testListOrgMembersWithoutSessionReturns401`, `FluentOrgStoreTests.swift:645 testListPackagesNonMemberReturnsNotFound` |
| B2 | 멤버 추가, 제거, 역할 변경 | 허용(마지막 owner 보호) | 거부(404) | 거부(404) | 거부(404) | 거부(401) | `Orgs/FluentOrgStore.swift:77-135, 328-340` | `OrgRouteTests.swift:318 testAddMemberNonOwnerReturns404`, `:402 testChangeRoleAsMemberReturns404`, `FluentOrgStoreTests.swift:450 testAdminCallerCannotManageMembers`, `:495 testCrossTenantRemoveReturnsNotFound`, `:411 testDemoteLastOwnerRejectedButTwoOwnersAllowsDemote` |
| B3 | 감사 이벤트, 멤버 목록, 토큰 발급과 폐기(세션 경로 기준) | 허용 | 거부 | 거부 | 거부 | 거부 | `Orgs/FluentOrgStore.swift:196-204, 221-307`. owner 멤버십이 없으면 찾을 수 없음으로 응답한다. | store 테스트는 member를 호출자로 쓴다(`FluentOrgStoreTests.swift:586`. `:698`, `:768`, `:855`는 미대조이다). admin 호출자의 거부는 `OrgAdminAuthorizationDBTests.swift`의 `testAdminCallerCannotUseOwnerOnlyAuditTokenAndMemberListing`이 확인한다(2026-12-23 추가, `8db5c54`, 3절 N5). |
| B4 | 결제(카드 등록, 조회, 해지, 청구서) | 허용 | 거부(404) | 거부(404) | 거부 | 거부 | `Billing/BillingController.swift:34, 77-85` | `RegistryWorkerTests/TossBillingDBTests.swift:403 testPaymentsMemberGets404`, `:508 testOwnerSessionAndCSRFRequiredAndCancellationRemovesKey`, `:1265 testExpiredConfirmationAndCurrentAdminCannotCharge`, `:2595 testUsageInvoiceAPIIsOwnerBoundAndExcludesOtherEnvironment`, `RegistryAPITests/TossPaymentReceiptTests.swift:38 otherOrganizationOrderOrAmountCannotConfirmPayment` |
| B5 | SSO 설정 | 허용 | 거부 | 거부 | 거부 | 거부 | `SSO/SSOController.swift:54, 84, 111`. owner가 아니면 403이다. | 비owner 거부는 `SSOEmergencyAdmissionDBTests.swift:88-95`가 member 역할로 확인한다(미대조). admin 호출자의 조회·변경 403은 `SSOAdminAuthorizationDBTests.swift`의 `testAdminCallerCannotReadOrWriteSSOSettings`가 확인한다(2026-12-23 추가, `8db5c54`, 3절 N5). |
| B6 | 초대 발급과 수락 | 발급 허용. owner 역할로는 초대할 수 없다. | 거부 | 거부 | 수락은 초대받은 이메일과 일치해야 한다. | 거부 | `Orgs/InvitationStore.swift:23-24, 79, 104`, `Orgs/InvitationController.swift:16-22` | 테스트 이름 미확인 |
| B7 | 패키지 bootstrap | 허용 | 허용 | 거부 | 거부 | 거부 | `Orgs/FluentOrgStore+Packages.swift:78-79` | `PackageAccessDBTests.swift:1340 testPackageBootstrapAllowsCurrentOwnerAndAdminWithoutWideningExistingCredentials`, `:1391 testPackageBootstrapRejectsMembersBeforeBodyAndRequiresSessionCSRF` |
| B8 | 패키지 grant 관리(주체 목록, grant 조회·설정·삭제) | 허용 | 허용 | 거부(404. 패키지 `admin` grant가 있어도 같다) | 거부(404. 대상과 주체 모두 같은 조직이어야 한다) | 거부 | `Orgs/PackageGrantController.swift:12`, `Orgs/FluentOrgStore+Packages.swift`의 `authorizePackageAdministrator`, `RegistryCore/Auth/Permission.swift`의 `actions(for:)` | `PackageAccessDBTests.swift:1597 testPackageGrantSubjectsAndWritesCannotCrossOrganizationBoundaries`, `:1636 testPackageGrantManagementRejectsMemberAdminGrantAndRequiresCSRFAndBoundedJSON`(본문 대조) |
| B8a | Team 관리(목록, 생성, 이름 변경, 삭제, 구성원 조회·추가·제거) | 허용 | 거부(404) | 거부(404) | 거부(404) | 거부(401) | `Orgs/TeamController.swift:11`, `Orgs/FluentOrgStore+Teams.swift`(모든 함수가 `authorizeOwnerLocked`를 쓴다) | `TeamAccessDBTests.swift:178 testTeamRoutesEnforceSessionCSRFCurrentOwnerAndObjectTenant`(본문 대조) |
| B9 | 서비스 계정 관리 | 허용 | 거부 | 거부 | 거부 | 거부 | `Orgs/ServiceAccountController.swift:31` | `PackageAccessDBTests.swift:2158 testServiceManagementIsOwnerOnlyTenantBoundedAndUsesSessionCSRF` |
| B10 | 미러 | 허용(세션 또는 `mirror:admin` Bearer) | 목록 조회만 허용, 생성·변경은 거부(404) | 목록 조회만 허용, 생성·변경은 거부(404) | 거부. 토큰의 조직과 경로의 조직이 다르면 403이다. | 거부 | `Mirrors/MirrorAuthentication.swift:7-19`, `Mirrors/FluentMirrorStore.swift`의 `listMirrors`(구성원 조회) | `DemotedOwnerWebhookDBTests.testDemotedOwnerResponsesStayPrivateOnEveryOrganizationRoute`(구성원 목록 조회 허용), `MirrorRouteTests.swift:139 testCreateNonOwnerReturns404`, `:198 testForeignOrgListReturns404`, `ObservationDBTests.swift:484` |
| B11 | JFrog 연동 | 허용 | 조회(목록, 단건, config, sync 상태)만 허용. 생성·수정·삭제·연결 시험·sync는 거부(404) | admin과 같음 | 거부(404) | 거부(401) | `JFrog/JFrogController.swift:6`, `JFrog/FluentJFrogStore.swift`의 `authorize(ownerOnly:)`, `authorizeOwnerWrite` | `JFrogStoreDBTests.swift:142 testOwnerMemberAndCrossTenantGates`(본문 대조. member 조회 허용과 쓰기 거부) |
| B11a | 서명(인증서, 신뢰 루트, 정책, 릴리스 서명) | 허용 | 조회만 허용. 쓰기와 인증서 승인 요청(`certificate-requests`) 조회는 거부(404) | admin과 같음. 비공개 패키지 단위 조회에는 패키지 read 권한이 필요하다. | 거부(404) | 거부(401) | `Signing/SigningController.swift:7`, `Signing/FluentSigningStore.swift`의 `authorize(write:)`, `canReadPackage` | `SigningStoreDBTests.swift:123 testMigrationsUniquenessAndTenantBoundaries`(본문 대조. member 조회 허용과 쓰기 거부), `:215 testPrivateReleaseLookupHidesOtherOrganizationsAndNonMembers`(본문 대조) |
| B11b | 릴리스 수명주기(상태 조회, yank) | 허용 | 거부(404. 조회 포함) | 거부(404. 조회 포함) | 거부(404) | 거부(401) | `Releases/ReleaseLifecycleController.swift:12`, `Releases/FluentReleaseLifecycleStore.swift`의 `lockedRelease` | `ReleaseLifecycleDBTests.swift:120 testNonOwnerAndCrossTenantCannotChangeRelease` |
| B12 | trusted publisher 등록과 폐기 | 허용(현재 owner) | 거부 | 거부 | 거부 | 거부 | `Publish/TrustedPublisherRegistrationController.swift:30` | `RegistryWorkerTests/TrustedPublisherRegistrationDBTests.swift:66 testOnlyCurrentOwnerCanRequestOrRevokeTrustedPublisher` |
| B13 | 본인 계정(`/api/account/*`) | 조직과 무관. 본인 세션이어야 하고, 화면의 계정 ID 헤더가 세션과 일치해야 한다. | 같음 | 같음 | 해당 없음 | 거부(401) | `Auth/AccountController.swift:19`, `Auth/AccountSecurityBoundary.swift:22-37` | 테스트 이름 미확인(`AccountCredentialContractTests.swift:26`에 후보가 있다) |
| B14 | 강등, 제거 직후의 요청 | 다음 요청부터 새 역할로 판정한다. 동시 강등은 직렬화되어 owner가 한 명 남는다. | | | | | `Auth/FluentSessionStore.swift:60-63`, `Orgs/FluentOrgStore.swift:328-340` | `FluentOrgStoreTests.swift:475 testStaleOwnerCannotMutateAfterDemotion`, `:512 testConcurrentDemotionsSerializeAndKeepOneOwner`, `ReleaseLifecycleDBTests.swift:299 testConcurrentOwnerDemotionBlocksAndThenDeniesYank`, `TossBillingDBTests.swift:1163 testOwnerRevocationDuringRegistrationCannotChargeOrInstallIssuedKey`, `:1683 testReconcileDoesNotReplayAnUnpaidRequestAfterOwnerRevocation`, `:2445 testCancellationWaitingForBillingLockObservesOwnerRevocation`, `:2897 testManualInvoicePrepareRejectsForeignEnvironmentAndRevokedOwner` |

B8, B8a, B11, B11a, B11b의 판정은 2026-12-25에 서버 코드를 다시 읽어 고쳤다. 해당 서버 디렉터리는 기준 커밋 이후 변경이 없다. 테스트는 실행하지 않았다.

### 2.2.1 조직 수별 조합

로그인한 사용자가 속한 조직이 0개, 1개, 여러 개일 때의 화면을 나눈다. 판정은 `d23ce86`의 `web/app/[locale]/(app)/dashboard/page.tsx`와 `web/e2e/organization-roles.spec.ts`에서 읽었다. 이 E2E는 실제 Next 인증 경로에 모의 API(`web/e2e/mock-api-server.mjs`)를 연결하며 영어 화면만 연다. 서버의 역할별 거부는 2.2절의 B 행이 다룬다.

| ID | 조직 수 | 역할 | 예상 결과 | 시험(`organization-roles.spec.ts`) |
|---|---|---|---|---|
| O1 | 0개 | 해당 없음. 멤버십이 없으면 조직 역할도 없다. | 200. 소속 조직이 없다는 제목과 조직 생성 링크를 보여 준다. 조직 선택 상자와 패키지 목록은 나타나지 않는다. | `zero organizations shows the signed-in empty state and creation link` |
| O2 | 1개 | owner로 확인 | 그 조직을 자동으로 고르고 주소에 `?org=<조직 ID>`를 붙인다. 선택 상자와 패키지가 그 조직의 것이다. admin과 member가 조직 하나에만 속한 경우의 시험은 없다. | `one organization is selected automatically and shows its package data` |
| O3 | 여러 개, 선택 전 | owner, admin, member | 자동으로 고르지 않는다. 조직 이름과 역할을 적은 링크 목록을 보여 주고 어느 조직의 패키지도 보여 주지 않는다. | `multiple organizations require selection and show the membership roles` |
| O4 | 여러 개, 선택 뒤 | owner | 패키지와 패키지 준비 링크가 보인다. `/billing?org=`는 200이다. | `owner sees the package and the controls allowed for the role` |
| O5 | 여러 개, 선택 뒤 | admin | 패키지와 패키지 준비 링크가 보인다. `/billing?org=`는 404이다. | `admin sees the package and the controls allowed for the role` |
| O6 | 여러 개, 선택 뒤 | member | 패키지는 보이고 준비 링크는 없다. `/billing?org=`는 404이다. | `member sees the package and the controls allowed for the role` |
| O7 | 여러 개, 전환 | owner인 조직에서 admin인 조직으로 | 주소와 선택 상자가 새 조직으로 바뀐다. 이전 조직의 패키지와 검색어는 남지 않는다. | `switching organizations discards the previous package data and search state` |

조직 수를 나누지 않는 조합과 이유는 다음과 같다.

| 조합 | 적용하지 않는 이유 |
|---|---|
| 로그인하지 않은 요청 × 조직 수 | 사용자를 모르므로 조직 수를 정할 수 없다. 관리 화면은 로그인으로 보낸다. |
| 공개 호스트(io) × 조직 수 | 공개 화면은 조직 권한을 쓰지 않는다. 관리 화면은 관리 호스트로 보낸다(A1). |
| 별칭(www, .net) × 조직 수 | 공개 정본으로 이동시키거나 거부할 뿐 화면을 제공하지 않는다(A2). |
| 이전 app(legacy) × 조직 수 | 허용한 GET 경로에 조직 자원 경로가 없다(A7, N9). 조직 업무는 관리 주 호스트에서 한다. |
| admin × 고객 조직 수 | 운영자 계정은 고객 조직의 멤버십과 독립이다(2.4절). |
| registry × 사용자의 조직 수 | 토큰은 한 조직에 묶이고 세션 쿠키로 신원을 얻지 않는다(2.3절). 같은 조직과 다른 조직의 구분만 적용한다. |
| artifact × 조직 수 | 서명 URL을 발급하기 전에 조직 권한을 판정한다. 이 호스트는 역할과 세션을 보지 않는다(A16, N8). |
| 조직 0개 × owner, admin, member | 역할은 멤버십에 붙으므로 조합이 생기지 않는다. |
| 본인 계정(B13) × 조직 수 | 계정 API는 조직과 무관하다. SSO 강제 여부에 따른 차이는 [계정 연결 문서](../p3-auth/account-connections.md)가 다룬다. |

### 2.3 registry 호스트의 토큰 종류 × 조직 × scope

`AuthGuard`는 scope만 검사하고, 역할과 조직 바인딩은 store가 담당한다(`Publish/AuthGuard.swift:8-9` 주석). 토큰 경로는 별도 검증 대상이다.

| ID | 인증 수단 | 조직 관계 | 판정 | 강제 위치 | 테스트 |
|---|---|---|---|---|---|
| C1 | 토큰 없음 | 해당 없음 | 공개 패키지 읽기는 허용. 비공개 패키지는 404. publish는 401. | `Read/ReadIdentityMiddleware.swift:29-52`, `Publish/AuthGuard.swift:32-34` | 테스트 이름 미확인 |
| C2 | `package:read` 조직 토큰 | 같은 조직 | 비공개 읽기 허용(200) | `Read/ReadIdentityMiddleware.swift:43-48` | `ReadAuthorizationRouteTests.swift:123 testOwnerOrgTokenReadsPrivate200` |
| C3 | `package:read` 조직 토큰 | 다른 조직 | 거부(404) | `Read/ReadIdentityMiddleware.swift:43-48`, `RegistryCore/Auth/PackageAuthorization.swift:94-97` | `ReadAuthorizationRouteTests.swift:142 testOtherOrgTokenReadsPrivate404` |
| C4 | scope가 부족한 토큰 | 같은 조직 | 거부(403) | `Publish/AuthGuard.swift:50-58` | 테스트 이름 미확인 |
| C5 | 만료되었거나 폐기된 토큰 | 모든 관계 | 거부(401) | `Publish/PublishAuthConfiguration.swift:76, 81`, `Publish/AuthGuard.swift:42-45`, `RegistryCore/Auth/PackageAuthorization.swift:70-80` | `AuthGuardTests.swift:57 testExpiredTokenReturns401` |
| C6 | 서비스 계정 credential(비활성, 폐기, 만료 포함) | 같은 조직 | 유효하면 grant 범위 안에서 허용. 비활성, 폐기, 만료이면 거부. | `Publish/PublishAuthConfiguration.swift:106-109`, `Publish/PublishAuthorization.swift:64-65`, `RegistryCore/Auth/PackageAuthorization.swift:81-92` | 테스트 이름 미확인(`PackageAccessDBTests.swift:2253, 2283, 2313`에 후보가 있다) |
| C7 | trusted publishing credential | 등록된 조직 | `package:publish`에만 허용. 다른 동작은 거부. | `Publish/AuthGuard.swift:52`, `Routes.swift:89-92` | 테스트 이름 미확인 |
| C8 | member가 발급한 토큰 | 같은 조직 | publish는 허용. | 강제 위치 미확인 | `PublishE2ETests.swift:517 testAsyncRoleDemotionToMemberPreservesPublishPermission` |
| C9 | 다른 조직의 토큰으로 비동기 publish 상태 조회와 취소 | 교차 조직 | 거부 | `Publish/PublishJobs.swift:81` | `PublishE2ETests.swift:758 testAsyncOtherOrganizationCannotReadOrCancelStatus` |
| C10 | 접수 뒤 멤버십이 제거된 토큰의 비동기 publish | 제거 직후 | 처리 단계에서 거부 | `Publish/PublishAuthorization.swift:56`. 재인가 함수의 정확한 위치는 미확인이다. | `PublishE2ETests.swift:507 testAsyncProcessingRejectsRemovedMembership` |
| C11 | Basic 인증 | 같은 조직 | publish에서는 password 자리의 토큰을 허용. `/api/tokens`에서는 거부. | Basic 처리의 정확한 줄은 미확인이다. | `TokenRouteTests.swift:342 testBasicAdminTokenIsRejectedWhileBearerCanListTokens` |
| C12 | 세션 쿠키, 운영자 쿠키 | 모든 관계 | 해당 없음. registry 경로는 쿠키로 신원을 얻지 않는다. | `Read/ReadIdentityMiddleware.swift:12-14`(주석) | 테스트 이름 미확인 |

### 2.4 admin 호스트의 운영자 역할 × 동작

운영자 역할은 `superadmin`, `operator`, `security`, `auditor`, `billing`, `support`의 여섯 개이다(`server/Sources/RegistryCore/Entities/OperatorAccount.swift:10-17`). 테스트의 역할 시나리오도 여섯 역할을 각각 다룬다(`OperatorPersistenceDBTests.swift:793-800`, 본문 대조). 동작별 허용 역할의 정본은 `docs/p3-auth/operator-authorization.md:5-17`이고, 역할 여섯 개와 동작 키 열두 개의 칸별 판정은 [운영자 역할·동작 표](../p3-auth/operator-role-action-menu-api.md)의 2.2절 표 A에 있다. 아래 표는 정본의 표에 코드 위치와 테스트를 붙인 것이다. 조직 관계 축은 해당 없음이다. 운영자 계정은 고객 조직의 멤버십과 독립이기 때문이다.

| ID | 동작 | 허용 역할 | 강제 위치 | 테스트 |
|---|---|---|---|---|
| D1 | 본인 계정 조회, 로그아웃 | 활성 역할을 가진 운영자 | `Auth/OperatorSessionGuard.swift:27-37` | 테스트 이름 미확인(`OperatorContextTests.swift:6`에 후보가 있다) |
| D2 | 역할 변경 대상 조회, 역할 부여와 회수 | superadmin | `Auth/OperatorActionController.swift:143, 187, 317`, `Auth/OperatorActionContext.swift:25` | `OperatorPersistenceDBTests.swift:706 testSupportOperatorCannotListTargetsOrRequestPrivilegedActionChallenges` |
| D3 | 감사 기록 조회 | superadmin 또는 auditor | `Auth/OperatorAuditController.swift:34` | `OperatorPersistenceDBTests.swift:832 testOperatorAuditRequiresAllowedRoleAndCommittedReadAudit` |
| D4 | 결제 조회, 대사, 취소 | superadmin | `Auth/OperatorPaymentController.swift:23, 51` | `OperatorPaymentRouteDBTests.swift`의 `testOperatorPaymentLookupRequiresSuperadminAndRecordsTheRead`, `testOperatorPaymentReconcileRequiresSuperadminAndNeverResubmits`(2026-12-23 추가, `8db5c54`). 다섯 역할의 403과 최고운영자의 조회·대사를 다룬다. |
| D5 | 권한이 회수되었거나 자격이 만료된 운영자의 기존 세션 | 거부 | 강제 위치 미확인 | `OperatorPersistenceDBTests.swift:1145 testOperatorSessionRejectsRevokedAuthorityAndExpiredCredentials` |
| D6 | 화면에 표시된 운영자와 세션의 운영자가 다른 요청 | 거부 | `Auth/OperatorSessionGuard.swift:33-37` | `OperatorPersistenceDBTests.swift:589 testDisplayedOperatorCannotActThroughAnotherOperatorsCurrentSession` |
| D7 | 고객 계정과 운영자 계정이 같은 식별자와 주소를 가진 경우 | 서로 독립 | 강제 위치 미확인 | `OperatorPersistenceDBTests.swift:1300 testCustomerAndOperatorWithSameUUIDAndEmailRemainIndependent` |
| D8 | 고객 데이터, 결제 자격, 인증 비밀, 등록되지 않은 작업 | 전체 거부(`operator-authorization.md:17`) | 강제 위치 미확인 | 테스트 이름 미확인 |
| D9 | security, operator, billing, support 역할의 개별 허용 동작 | security는 릴리스 조회, 격리, 복원만 허용된다. operator, billing, support는 본인 계정 조회와 로그아웃 외에 허용 동작이 없다. | `Auth/OperatorActionContext.swift:17-27` | `OperatorPersistenceDBTests.swift:782 testSensitiveActionOptionsRequireAnAllowedActiveOperatorRole`(역할 시나리오 793-801행 본문 대조) |

## 3. fixture 없음 목록(테스트가 확인되지 않은 고위험 조합)

"미발견"은 아래에 적은 검색 범위에서 찾지 못했다는 뜻이며, 저장소 전체에 없다는 뜻이 아니다. 이름과 문자열 검색에 근거하므로, 문자열을 조합해 경로를 만드는 테스트는 이 검색에 잡히지 않는다. "설계 의도 확인"은 테스트 공백은 사실이지만 코드가 그 조합을 의도대로 강제한다는 뜻이며, 테스트가 없는 것이 의도라는 뜻이 아니다. "미대조"는 검증 보고가 전달한 위치이고 이 문서를 쓰면서 원본을 다시 읽지 않았다는 뜻이다.

| ID | 조합 | 왜 고위험인가 | 확인한 범위와 결과 |
|---|---|---|---|
| N1 | registry 호스트에서 관리 접두사 목록 밖의 `/api/*` 경로(`/api/account/*`, `/api/sso/*`, `/api/invitations/*`, `/api/billing/*`, `/api/operator/*`, `/api/signing/*`) | `host-contract.md:49`는 "registry의 관리 UI/API는 404"라고 적는다. 기준 커밋의 엣지 차단 목록은 5종뿐이고(`infra/caddy/Caddyfile:237`), 같은 파일 236행 주석은 "목록을 함께 갱신하지 않으면 그 라우트가 레지스트리 호스트에 열린다"고 적는다. 서버는 고객 관리 API의 호스트를 검사하지 않는다. | 기준 커밋에서는 registry 호스트를 대상으로 이 접두사를 검사하는 fixture가 미발견이다. `registry-api-scope-edge-only` fixture는 목록 밖 `/api/*`가 api에 도달함을 확인한다. 완화 요인은 두 가지이다. 세션 쿠키가 host-only라서 브라우저는 registry 호스트로 쿠키를 보내지 않는다. `/api/operator/*`는 서버가 403으로 막는다(`Auth/OperatorConfiguration.swift:42-44`). **v0.19.6에 담긴 커밋 `7f880b4`가 이 공백을 닫았다.** 차단 목록을 11개 접두사로 늘리고, 엣지 fixture에 접두사별 루트와 하위 경로의 404 검사(`registry-management/api/<접두사>`)와 `registry-trusted-exchange` 통과 검사를 추가하며, 서버의 경로 등록과 매처가 어긋나면 실패하는 스크립트 테스트 `test_registry_management_matches_server_routes`(`scripts/tests/test_host_migration_configuration.py`)를 추가한다. 커밋 메시지는 운영 v0.19.4가 2026-12-19에 `/api/account`에 401로 응답했다고 적는다. v0.19.6 배포 뒤 2026-12-24에 같은 경로가 404로 응답하는 것을 확인했다. |
| N3 | 고객 세션 쿠키와 운영자 쿠키를 함께 가진 브라우저 | 한 사람이 두 신원을 가질 때 CSRF와 신원이 섞이는지 확인이 필요하다. | 설계 의도 확인. 2026-12-19 조사에서는 두 쿠키를 함께 보내는 테스트가 미발견이었다. 코드는 두 신원을 분리한다. 운영자 세션 가드는 운영자 쿠키 이름만 읽고(`Auth/OperatorSessionGuard.swift:27-32`), 고객 세션 가드는 고객 쿠키 이름만 읽는다(`Auth/SessionGuard.swift:14`). 두 영역의 CSRF는 대조하는 쿠키와 대상 문자열이 다르며(`Auth/OperatorSecurityBoundary.swift:31-54`, `Auth/DashboardCSRF.swift:9-17`), 토큰이 서로 통하지 않음은 `OperatorCSRFTests.swift:16-30`이 확인한다. **2026-12-23에 시험으로 채웠다(`8db5c54`).** 고객 경로는 `OperatorSessionGuardTests.swift`의 `testBothRealmCookiesResolveOnlyTheCustomerSessionOnCustomerRoutes`가, 운영자 경로는 `OperatorRealmSeparationDBTests.swift`의 `testBothRealmCookiesResolveOnlyTheOperatorSessionOnOperatorRoutes`가 두 영역의 쿠키를 함께 보낸다. 각 경로는 자기 영역의 세션만 해석하고 다른 영역의 CSRF 토큰은 403으로 거부한다. 브라우저에서 두 쿠키가 한 호스트로 함께 전송되는 조건은 미확인이다. |
| N4 | 로그인한 브라우저에서 조직 0개, 1개, 여러 개 × 역할별 화면과 조직 전환 | 수용 기준 1과 2의 핵심 축이다. | 2026-12-19 조사에서는 조직 수와 역할을 축으로 하는 spec이 미발견이었다. **2026-12-25에 `e7b5bbf`가 E2E로 채웠다.** `web/e2e/organization-roles.spec.ts`의 시험 7개가 조직 0개, 1개, 여러 개와 세 역할, 조직 전환을 확인한다(본문 대조, 2.2.1절 O1~O7). 실제 Next 인증 경로와 모의 API를 쓰고 영어 화면만 연다. [`d23ce86` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324)에서 7개가 모두 통과했다. `0b208ee`가 강등 시험 2개를 더했다(N10). 운영에서 로그인한 화면은 확인하지 않았다. |
| N5 | admin 역할의 SSO 설정, 감사 조회, 토큰 관리 거부(세션 경로) | admin은 owner와 member 사이의 역할이라 누락되기 쉽다. | 설계 의도 확인. 2026-12-19 조사에서는 admin 역할을 호출자로 써서 거부를 검증하는 테스트가 미발견이었다. 세션 경로의 코드는 owner만 허용한다. 감사 조회는 owner 멤버십이 없으면 찾을 수 없음으로 응답하고(`Orgs/FluentOrgStore.swift:196-204`), SSO 설정은 owner가 아니면 403이다(`SSO/SSOController.swift:84, 111`). 코드가 admin과 member를 같은 분기(owner가 아님)로 거부하므로 코드 결함은 아니다. **2026-12-23에 시험으로 채웠다(`8db5c54`).** 감사 조회, 토큰 발급·목록·폐기, 멤버 목록은 `OrgAdminAuthorizationDBTests.swift`의 `testAdminCallerCannotUseOwnerOnlyAuditTokenAndMemberListing`이, SSO 설정 조회·변경은 `SSOAdminAuthorizationDBTests.swift`의 `testAdminCallerCannotReadOrWriteSSOSettings`가 admin을 호출자로 써서 거부를 확인한다. |
| N6 | 역할 강등 직후에 결제 webhook이 늦게 도착하는 경우 | 수용 기준 3의 "중간 권한 회수"와 "결제 webhook 지연"이 겹치는 조합이다. | 권한 회수와 결제 흐름의 조합은 저장소 테스트가 있다(B14 행). 2026-12-19 조사에서는 webhook 지연과의 결합이 격리 실증 코멘트 C-7206204574에만 있었다. **2026-12-25에 `bf4736d`가 시험으로 채웠다.** `DemotedOwnerWebhookDBTests.swift`의 `testDelayedWebhookSettlesOnceWithoutRestoringDemotedOwnerAccess`(본문 대조)가 강등 전에 결제한 주문의 웹훅을 강등 뒤에 보낸다. 같은 웹훅을 동시에 두 번, 이어서 한 번 더 보내도 이벤트는 1건이고 결제는 한 번만 확정된다. 강등된 사용자의 결제 조회와 해지는 계속 404이고 역할은 member로 남는다. 대기 순서는 sleep이 아니라 DB 잠금 관찰로 맞춘다. 이 시험은 [`d23ce86` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156)에서 통과했다. 실제 결제사의 재전송과 지연은 확인하지 않았다. |
| N7 | split 프로필을 켠 상태에서 실제 Next와 실제 Vapor를 결합한 요청 | 엣지 fixture의 upstream은 합성 서버이다. 엣지가 통과시킨 요청을 서버가 계약대로 처리하는지는 별개의 사실이다. | `HostMigrationBrowserFixtureTests.swift:24 testHostMigrationBrowserPhase`가 이 결합을 다루지만 CI에서 skip된다(C-7141564551). 격리 환경에서의 실행 기록은 C-7192128024에 있다. |
| N9 | 이전 app 호스트의 읽기 allowlist 경로 × 비소속 사용자 | 이관 중에 허용되는 읽기 경로가 조직 경계를 지키는지 확인이 필요하다. | 설계 의도 확인. 2026-12-19 조사에서는 `DashboardHostMigrationTests`와 `DashboardOriginsTests`에 교차 조직 사례가 미발견이었다. 이 조합은 호스트에 따라 인가가 달라지는 구조가 아니다. 이전 호스트의 GET 허용 목록은 다섯 경로이고 정확히 일치할 때만 허용하며(`Auth/DashboardOrigins.swift:66, 89-91`), 조직 ID를 경로에 담는 GET 경로가 없다. 조직 ID가 들어가는 허용 경로는 POST 결제 승인 하나이다(`Auth/DashboardOrigins.swift:69-72`). **2026-12-23에 시험으로 채웠다(`8db5c54`).** `DashboardOriginsTests.swift`의 `legacyReadsOfOrganizationResourcesAreNotAllowed`가 조직 자원 경로의 GET·HEAD가 허용 목록에 없음을, `DashboardHostMigrationTests.swift`의 `testLegacyHostRejectsOrganizationResourceReads`가 이전 호스트의 조직 자원 GET이 409임을 단언한다. 교차 조직 사용자를 직접 쓰는 사례는 여전히 없다. |
| N10 | 강등 직후의 SSR 화면과 캐시 | API는 다음 요청부터 거부하지만, 화면이 이전 역할의 내용을 캐시에서 보여 줄 수 있다. | 설계 의도 확인. 후보 테스트 `DashboardCachePolicyTests.swift:34 testManagementSuccessIsPrivateForAnonymousCookieAndBearerRequests`와 `:67 testCorsPreflightIsPrivateAndPreservesTheAllowedOrigin`은 `/api/*` 응답의 캐시 헤더만 다룬다. 앱 레이아웃이 요청마다 세션 사용자를 조회한다는 점(`web/app/[locale]/(app)/layout.tsx:22`, `web/lib/auth/session.ts:17, 59-62`)은 미대조이다. **2026-12-25에 모의 API E2E 3건으로 일부를 확인했다**(`0b208ee`, `d4b3647`, [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400) 통과, [수용 원장](../p4-validation/acceptance-ledger.md#bb11091-작업-트리-실행)). `organization-roles.spec.ts`의 `an owner demoted to {역할} gets no owner content from documents, navigation or the session recheck` 2건은 같은 세션에서 owner를 admin과 member로 낮춘다. 결제, 토큰, 감사 문서는 강등 전 200, 강등 뒤 404이고 모두 no-store이며 owner 자료가 없다. 메뉴로 결제에 다시 들어가면 404다. `operator.spec.ts`의 `a superadmin demoted to support loses the privileged sections on recheck and reload`는 권한을 다시 확인한 뒤와 새로고침 뒤에 개요 메뉴만 남는 것을 확인한다. 처음에는 강등 직후 브라우저의 뒤로 가기를 누르면 서버에 요청하지 않고 이전 owner의 결제 화면이 다시 보였다. `SessionVerification`이 방문 기록 이동에서도 권한을 다시 확인하게 고쳤고, 확인 창이 화면을 덮은 채 새로고침을 요구하는 것을 같은 시험이 판정한다. 이전 내용은 새로고침 전까지 문서에 남는다. 팀과 SSO 화면, 실제 API, 운영은 미확인이다. |

### 3.1 테스트가 확인되어 목록에서 뺀 조합

아래 두 조합은 처음에 "fixture 없음"으로 분류했으나, 테스트 본문을 읽은 결과 해당 테스트가 있었다.

| ID | 조합 | 근거가 되는 테스트 | 남은 공백 |
|---|---|---|---|
| N2 | 유효한 운영자 쿠키를 가진 요청이 관리, registry, 공개 호스트의 운영자 API로 가는 경우 | `OperatorPersistenceDBTests.swift:744 testSensitiveActionsRejectMissingBindingAndInvalidRequestBoundaries`(본문 대조). 최고운영자 계정과 유효한 세션을 만들고(752-755행), 운영자 세션 쿠키와 CSRF와 표시 운영자 ID가 들어 있는 헤더에서 Host만 관리 호스트로 바꾼다(759행). 열한 개 동작 각각의 챌린지 발급과 완료 요청이 403이고(765-772행), 거부된 요청이 챌린지를 남기지 않는다(777-778행). 강제 위치는 A5 행의 세 겹이다. | 이 테스트는 POST 두 경로만 다룬다. 유효한 운영자 쿠키로 잘못된 호스트의 GET 경로(`/me`, `/audit`, 두 조회)를 호출하는 테스트는 미발견이다. 잘못된 호스트 값은 하나뿐이다. 전역 미들웨어를 켠 상태에서 유효한 쿠키를 보내는 테스트는 미발견이다. |
| N8 | artifact 호스트에서 다른 조직의 서명 URL, 권한 회수 뒤에도 유효한 서명 URL | `ReadDenyAuditRouteTests.swift:474 testUnauthorizedProductionArchiveNeverSigns`(본문 대조). 토큰 없음, 잘못된 토큰, 다른 조직 토큰에서 404이고 서명 호출이 0회이다(475-489행). 서명 URL은 운영 환경의 비공개 패키지에만 발급하고(`Read/PackageController.swift:266`), 유효 시간은 60초로 고정되어 있다(`:270-271`). 만료 상한을 확인하는 테스트(`ReadDenyAuditRouteTests.swift:368-388`, `S3SignedDownloadURLTests.swift:128-154`)는 미대조이다. | 권한 회수 뒤에도 이미 발급된 URL은 최대 60초 동안 유효하다. 이 잔존 구간은 결함이 아니라 문서에 적힌 설계이다(`docs/p2-host-org/team-rbac-contract.md:107`, `docs/operations/runbook.md:78-79`). 이 구간을 직접 다루는 테스트는 없다. 서명 변조와 만료의 403을 확인하는 통합 테스트가 CI에서 실행되는지는 미확인이다. |

## 4. 장애 시나리오와 rollback 계약의 분류

### 4.1 수용 기준 3의 시나리오별 분류

| 시나리오 | 문서로 확정할 수 있는 항목 | 격리 실증 근거 | 운영 실행이 필요한 항목 |
|---|---|---|---|
| 패스키 분실 | 이전 app 호스트에 남기는 복구 경로 목록과 거부 응답(A7 행), 새 패스키를 이전 호스트에서 등록할 수 없다는 규칙 | C-7192128024, C-7505238898 | 실제 인증기와 실제 메일로 복구를 끝까지 수행하는 실증 |
| IdP 실패 | 새 SSO 시도는 관리 주 호스트에서만 시작하고, 기존 callback만 원래 호스트에서 소비한다는 규칙(A8 행, `auth-migration.md:61`) | `SSODBTests.swift:173`(이름만 확인), `scripts/sso-keycloak-proof.sh`(존재만 확인) | 실제 IdP의 장애와 시간 초과에서의 동작 |
| 메일 지연 | 재설정 3,600초, 초대 7일 등 유효 시간과 만료 뒤의 안내(`auth-migration.md:58-60`) | C-7517367997, C-7526269939 | 외부 메일 사업자의 지연과 반송. 근거로 든 두 실증은 메일 요청 접수와 발송 작업을 거치지 않는다. 이메일 인증 메일과 비밀번호 재설정 메일은 v0.15.0부터 v0.19.8까지 발송되지 않았다. 소스와 격리 실행으로 확인했으며 운영에서는 측정하지 않았다. `e5caa64`에서 고쳤지만 2026-12-25 현재 배포하지 않았다. `SR-HOST-587-WT-04`가 요청 접수부터 링크 소비까지 격리 환경에서 확인했다([수용 원장](../p4-validation/acceptance-ledger.md#587-호스트-시험-id)). |
| 일부 DNS 반영 | 프로필별 호스트 응답(A17 행), 반영 전 호스트가 404를 유지한다는 규칙 | C-7206105794, C-7506859420 | 실제 DNS 등록, TTL, TLS 발급, 지역별 반영 차이 |
| 구/신 버전 혼재 | 이미지와 환경 파일을 함께 되돌려야 한다는 규칙 | C-7206105794, C-7206204574, C-7265150220 | 운영 배포 중의 혼재 구간 관측 |
| 중간 권한 회수 | 요청마다 역할을 다시 읽는다는 규칙과 404 응답(B14 행) | C-7141608932, C-7206204574 | 없음. 저장소 테스트로 닫을 수 있다. N6은 `bf4736d`가 채웠다. N10은 `0b208ee`와 `d4b3647`의 브라우저 시험이 확인한다. |
| 결제 webhook 지연 | 중복 이벤트와 부분 취소에서 권한을 다시 확인한다는 규칙 | C-7206204574(합성 이벤트), `DemotedOwnerWebhookDBTests.swift`(N6, `d23ce86` 서버 CI 통과) | 실제 결제 사업자의 재전송과 지연 |

### 4.2 rollback 3단계의 분류

현재는 전환 전 단계다. app 종료 시한을 새로 지정하지 않는다. 단계 구분은 C-7456133961과 `docs/p2-host-org/infra-transition.md:65-76`을 따른다.

| 단계 | 문서로 확정할 수 있는 항목 | 운영 실행이 필요한 항목 |
|---|---|---|
| 전환 전 | 프로필을 disabled로 되돌리는 절차, 되돌린 뒤의 호스트별 예상 응답(엣지 230건, C-7456133961) | console과 admin의 DNS 및 TLS 준비 상태 확인 |
| 신규 쓰기 이후 | 복구할 수 있는 항목과 없는 항목의 목록(새 호스트에서 등록한 패스키, 새 세션 등), 이미지와 환경 파일을 함께 복원해야 한다는 규칙(C-7265150220) | 실제 복귀 실행과 사용자 영향 확인, 마지막 성공 배포의 환경 버전 대조 |
| 이전 app 종료 이후 | 되돌릴 수 없는 시점의 정의와 중단 판단 기준. 격리 환경에서 기한을 다시 미래로 바꿔도 폐기한 세션, 소비한 재설정 토큰, 이전 비밀번호는 되살아나지 않았다(`SR-HOST-587-WT-02`, [수용 원장](../p4-validation/acceptance-ledger.md#bb11091-작업-트리-실행)). 이어서 `SR-HOST-587-WT-03`이 Caddy, API, 결제사 대역, 패스키, 권한 철회와 이전 바이너리(0.19.4)를 넣어 전환, 종료, 되돌림을 실행했다. 두 되돌림에서 폐기한 자격과 취소한 결제는 되살아나지 않았고 이미 확인한 주문은 다시 청구되지 않았다. 실제 웹 화면, 실제 인증기, 외부 IdP, 실제 결제사와 실제 DNS는 포함하지 않았다. | 종료 시점의 승인과 실행, `LEGACY_APP_ORIGIN_UNTIL` 기한의 운영 값 확정 |

rollback 계약 전체에 대해 문서로 확정할 수 있는 것과 운영 실행이 필요한 것은 다음과 같다.

- **문서로 확정할 수 있는 항목**: 호스트×인증×조직×역할의 유효 조합과 비적용 이유(2절), 3단계 복귀 절차와 복구 불가 항목, 중단 기준과 담당 역할(실명 없이 역할 이름으로), P3와 P4 인계 이슈 주소, fixture의 준비와 실행과 정리 명령, 결정 이슈 목록.
- **운영 실행이 필요한 항목**: console과 admin의 DNS 등록과 TLS 발급, split 및 operator 프로필의 활성화, 실제 IdP와 외부 메일과 결제 사업자를 쓰는 실증, DNS의 부분 반영과 TTL 관측, #627의 운영 보관소와 역할과 키 승인, 운영에서의 기동과 복귀 실증.
- 자동 롤백이 운영 환경 파일을 복원하지 않았다는 관측(C-7250952270)과 암호화된 환경 버전 조회 실증(C-7402041681)은 격리 환경의 결과이다. 운영 보관소에서 같은 결과가 나오는지는 #627의 승인 뒤에만 확인할 수 있다.

## 5. 확인하지 못한 것

- N10의 강등 시험 3건을 빼면 표에 적은 테스트를 이 문서를 위해 실행하지 않았다. 이름과 줄 번호는 `23c27ff` 기준이다.
- N1의 실제 응답 코드는 미확인이다. 코드와 설정을 대조한 결과만 적었다.
- 별칭 스니펫을 가져오는 호스트 변수 이름, Basic 인증 처리 줄, 비동기 publish의 재인가 함수 위치는 미확인이다.
- B6, B13 행과 2.3절의 C1, C4, C6, C7, C12 행, 2.4절의 D1, D8 행의 테스트 이름은 미확인이다.
- 2026-12-23에 추가한 시험(B3, B5, D4, N3, N5, N9)은 `server/Tests/RegistryAPITests/`에서 이름을 확인했고 줄 번호는 적지 않았다. 병합본 `5acc084`의 Linux 전체 실행에서 XCTest 1317건 실패 0(skip 21)이었다. 실행 기록은 [s18 계획](../s18-closeout/plan.md) 5단계에 있다.
- `docs/p2-host-org/auth-migration.md`의 본문 전체와 `intent/` 디렉터리는 읽지 않았다.
- C-6859992375가 언급한 초기 감사 로컬 자료(`587-initial-audit`, `587-route-audit` 등)는 커밋되지 않은 로컬 작업 파일이다. 고위험 사례 14건은 [수용 원장](../p4-validation/acceptance-ledger.md#587-고위험-사례)으로 옮겼다.
- 2.2.1절과 N4의 시험은 CI 기록으로 통과를 확인했다. N6의 시험도 [`d23ce86` 서버 job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156)에서 통과했다.
- 2.2절의 행과 `team-rbac-contract.md`의 F01~F14, `host-contract.md`의 P2-A 검증 ID를 일대일로 연결하지 않았다.
