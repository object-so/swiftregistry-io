# Package access·서비스 계정 구현 중간 계약 (#586)

상태: 작업 트리에 모델·schema·snapshot migration을 작성하고 격리 검증 중이다.
HTTP 인가와 관리 API에는 아직 연결하지 않았다. 테이블의 존재나 backfill 성공을 접근 제어 완료로 해석하지 않는다.

## 새 모델

| 모델 | 책임 | 보존 조건 |
|---|---|---|
| `PackageAccessLevel` | read/publish/admin의 package 동작만 표현 | org/mirror/legacy 동작을 부여하지 않음 |
| `PackageGrant` | 현재 조직 Membership, Team, ServiceAccount 중 한 주체의 패키지 allow | 주체는 정확히 하나, package/scope/주체가 모두 같은 조직 |
| `TokenPackageAccess` | 기존 조직·사용자 토큰의 package 자원/동작 상한 | 원래 token scopes를 확대하거나 덮어쓰지 않음 |
| `ServiceAccount` | 조직 소유 자동화 주체 | creator는 감사 메타데이터이며 소유자나 조직 역할이 아님 |
| `ServiceAccountCredential` | 별도 저장소의 hash·수명·package scope | 기존 org-only Token 행으로 가장하지 않음 |
| `ServiceCredentialPackageAccess` | 발급 credential에 고정한 package 상한 | 계정의 현재 grant와 별도로 교집합이 필요 |

신규 서비스 credential의 구현 정책은 기본 30일·최대 90일·회전 중첩 최대 24시간이다.
이는 외부 규약의 강제값이나 사람의 formal approval이 아니라, 명시한 자체 정책안을 신규 유형에 적용한 에이전트 구현 결정이다.
기존 Token의 만료·scope·hash·UUID는 변경하지 않는다. credential 회전/활성 개수·폐기·재인가 store는 아직 미구현이다.

schema는 package/scope, scope/organization, 주체/organization의 복합 FK를 강제한다.
서비스 계정 creator와 credential issuer의 사용자 FK는 삭제 시 NULL이며 조직 소유 행을 사용자와 함께 삭제하지 않는다.
활성 서비스 계정 이름은 조직 안에서 유일하다. 비활성 계정의 이름을 재사용하더라도 새 UUID에 옛 grant를 붙이지 않는다.
서비스 credential은 canonical package scope만 저장하며 만료·hash 형식을 Core와 DB가 각각 검증한다.

## 기존 접근 snapshot

- migration 시 존재하는 조직 Membership과 해당 조직의 패키지 UUID 쌍에만 publish 수준의 호환 grant를 만든다.
- owner/admin의 일반 package 상속과 더 좁은 기존 store 조건은 별도 인가 규칙이며 이 행을 admin으로 확대하지 않는다.
- 기존 Token과 해당 조직의 기존 package UUID 쌍에는 원래 scope가 허용한 상한만 만든다. user-bound Token은 현재 membership이 있어야 하며 member의 package admin을 만들지 않는다.
- org-only Token은 기존부터 조직 소유이므로 human issuer를 추정하지 않는다. 사용자 탈퇴를 이유로 그 조직 소유권을 바꾸지 않는다.
- 미래 package/member/token에 적용되는 wildcard나 자동 grant를 만들지 않는다. 새 package 생성·예약 및 새 credential의 명시적 cap 지정 흐름은 HTTP 연결 전에 완성해야 한다.

new package를 대상으로 이미 대기 중인 게시가 있으면 snapshot에 그 package UUID가 없을 수 있다.
따라서 migration은 기존 `publish-queue` advisory lock을 먼저 얻고 queued/processing 행이 있으면 실패한다. job을 삭제하거나 취소해 통과시키지 않는다.
이 guard만으로 구버전의 동기 요청이나 구버전 rollback을 안전하게 만들지는 못한다.
실제 전환에서는 기존 API/worker의 admission·진행 중 동기 요청·job을 배포 계약에 따라 정리하고 혼합 버전 인가를 차단해야 한다(#587).

## 코드 실측으로 확인한 연결 지점

| 현재 경로 | 현재 동작 | 다음 변경 |
|---|---|---|
| `PublishTokenAuthenticator.authenticate` | Token hash/expiry/revocation에서 신원 생성 | 별도 service credential·계정 상태·안전한 actor 식별자. 기존 신원과 혼동 금지 |
| `ReadIdentityMiddleware`, `ReadIdentity` | 허용 조직 집합으로 private read | package별 현재 cap/grant 교집합, public 익명 read 의미 보존 |
| `ReadAuthorization`, `FluentPackageQuery` | visibility/owner org predicate | package UUID까지 판정에 전달. metadata/manifest/archive/identifiers 공통 적용 |
| `FluentPackageSearch` | 조직 visible CTE에서 count/limit/offset | 같은 package 권한을 count·page 이전 visible 집합에 적용 |
| `FluentPublishStore.reservedPackage` | scope의 조직 귀속·중복 검사 | 현재 package 권한과 신규 package bootstrap |
| `FluentPublishStore.persist` | queue lock 후 최종 scope·plan·서명 재검사 | 동기·비동기 모두 최종 credential/grant 재인가 |
| `PublishJobs.reauthorize` | JSON의 tokenID로 Token 재검사, user-bound면 membership 재검사 | service credential과 account/cap 분기, 기존 JSON 호환·미지 신원 fail closed |
| `PublishJobs.owned` | 같은 조직 job이면 status/cancel 허용 | package 제한 credential의 다른 package job 노출·취소 방지 |
| Token 발급 두 경로 | owner session 또는 org-admin Bearer로 발급 | 새 package cap 명시, Bearer 발급은 현재 발급자 scope/cap보다 넓어지지 않음 |
| org package 목록·관리·서명/lifecycle | 각 store의 기존 인가 | 새 grant를 추가 제한으로 적용하고 owner-only 도메인을 확대하지 않음 |

현재 `PublishJob`에는 Token FK 컬럼이 없다. credential 식별자는 `input_json`의 `QueuedPublishInput`에 있다.
구버전이 새 service credential을 Token으로 해석하지 않도록 별도 credential 식별자와 fail-closed 분기가 필요하다.
최종 인가 교체 전에는 이 schema를 운영에 적용하지 않는다.

## 형식 검사 회귀

새 credential의 hash 경계를 대조하며 공용 `Checksum.isSHA256Hex`가 Unicode grapheme의 문자 정렬을 hex 범위로 사용함을 확인했다.
격리 Swift에서 64개 Character/67개 UTF-8 byte인 값이 기존 predicate를 통과했다.
실제 공용 함수의 regression test도 실패시켰고, 64개 ASCII UTF-8 byte의 `0-9a-f`만 허용하도록 수정했다.
이는 형식 검사 결함의 근거이며 인증 우회나 checksum 검증 우회를 재현했다는 뜻은 아니다. DB의 기존 hex CHECK는 유지한다.

DB 거부·backfill·탈퇴/재가입·삭제/재생성·수명·기존 Team HTTP regression 및 공용 Core 전체를 격리 Linux에서 재검증했다. build/test 종료 코드 모두 0이며 package access DB 7개가 모두 통과했다. XCTest 45개와 Swift Testing 531개가 통과했고 skip은 0개다.
새 migration 두 개를 추가한 순서 기대값을 반영하고, Core 번역 대조에 필요한 web/messages 3개 파일을 읽기 전용 fixture에 복사했다. 최초 누락 입력·순서 실패 결과는 별도로 보존했다.
잘못된 FK fixture가 unique 제약에 먼저 걸린 최초 결과는 보존하고, 별도 Token으로 FK 자체를 검증하도록 고쳤다. 기대 SQLSTATE를 느슨하게 바꾸지 않았다.

다음 수용은 HTTP/store enforcement, credential 회전·폐기/동시성, OpenAPI/웹/CLI/MCP 영향, 실제 API 브라우저와 전체 필수 CI까지 포함한다.

## 패키지 판정 연결 진행

`PackagePrincipal`은 인간 user/org, 기존 Token/org, 별도 service credential/org를 구분한다.
`PackageAuthorization`은 현재 DB의 같은 조직·역할·direct/Team grant·credential scope·package cap·만료/폐기/정지를 한 SQL predicate로 평가한다.
owner/admin의 기존 일반 package 역할 상속은 인간에게만 적용하고, 조직 token과 서비스 credential은 명시 cap 없이 허용하지 않는다.
서비스 계정 발급자 탈퇴는 소유권이나 권한을 자동 변경하지 않는다.

작업 트리의 `ReadAuthorization`·`FluentPackageQuery`는 principal이 있을 때 이 판정을 사용하도록 연결 중이며,
검색은 visible CTE에서 같은 predicate를 사용해 결과 수와 페이지를 계산하도록 작성 중이다.
이는 아직 요청 middleware의 실제 principal 생성·service 인증·게시 재인가 완료가 아니다.
기존 org 집합/순수 predicate 진입점은 내부 도구·명시적 테스트 호환 경로이며 운영 요청은 principal 경로로 전환해야 한다.
새 DB fixture는 다중 Team의 잔존 allow, member의 admin 상한, 만료/폐기/정지, 발급자 탈퇴,
5개 읽기 표면 및 검색 total/offset의 현재 grant 반영을 실제 실행하도록 추가했다. 결과 확인 전에는 통과로 표시하지 않는다.

### 추가 실행 근거

공통 predicate 단계는 XCTest 48개 + Core 531개(579개), 읽기 표면 단계는 XCTest 50개 + Core 531개(581개)가 통과했다. 두 단계는 실패·skip 0개다.
서비스 인증 확대 단계는 XCTest 82개 중 Redis 통합 1개가 환경 미설정으로 skip됐고 나머지 81개와 Core 532개가 통과했다. 이 실행을 skip 없는 전체 성공으로 세지 않는다.
별도 소유 Redis(외부 network 없음·loopback·tmpfs·128MiB)에서 해당 검사를 후속 실제 실행한다.

별도 `swr_sa_` + 43자 URL-safe random credential을 생성하며 hash만 별도 테이블에서 조회한다.
기존 Token의 표준 생성 형식은 그대로 유지한다. 새 예약 접두사+길이를 서비스 credential의 명확한 형식으로 정했다.
서비스 신원은 user/token ID가 아닌 service-account/credential UUID를 보유하고, 감사 label에도 두 UUID를 안전하게 남긴다.
정지·폐기·유효 기간·scope를 현재 DB에서 확인하며 package 허용은 별도 predicate에서 다시 검사한다.
원문이 기존 로그/감사 마스킹에 전부 포함되는 Core 검사도 추가했다.

실제 Bearer/Basic HTTP fixture를 이전 org-summary 요청 연결에 실행해 cap 부재·grant 회수 뒤의 잘못된 200과 검색 total/offset 노출을 확인했다.
이는 새 ACL 계약과 구형 판정의 불일치를 재현한 red 근거다. 새 principal 요청 연결의 통과나 운영 상태를 의미하지 않는다.
원장: `586-package-access-request-red-*`. 요청 경로는 org 요약을 허용 근거로 사용하지 않도록 전환 중이다.

Redis의 원자적 counter 검사는 소유한 일회용 Redis에서 실제 1건 실행되어 build/test exit 0·skip 0으로 통과했다.
이는 앞선 skip을 별도 실행으로 보완한 근거이며, 다른 인증 테스트와 동일 실행이었다고 합치지 않는다.
원장: `586-package-access-redis-green-*`, 리소스 `586-redis-state.json`.

게시 최종 저장에서는 이 SQL predicate를 사전 조회 한 번으로 대체할 수 없다.
현재 조회는 해당 statement의 상태이며, 최종 transaction에서 권한 변경과 직렬화하고 다시 검사해야 한다.
owner·membership·credential·grant의 잠금 순서와 삭제/cascade·정지/회수 경합은 게시 연결 단계에서 실제 DB로 검증할 미완료 항목이다.

추가 영향 경로로 package의 scope/조직 이관도 대조해야 한다.
새 package/scope/org 복합 FK가 기존 이관을 거부하거나, 이전 조직의 grant/cap이 새 조직에 따라가는 결과를 만들지 않아야 한다.
같은 조직 안의 rename/이관과 다른 조직으로의 transfer를 구별해 store·계약·기존 통합 fixture에서 확인할 미완료 항목으로 남긴다.
새 패키지 bootstrap은 현행 owner/admin 인간 관리 권한과 명시 credential cap 발급 흐름으로 연결해야 하며,
이를 피하려고 org token에 미래 package wildcard를 부여하지 않는다.

### 요청 연결 최종 선택 검사

현재 작업 트리 복사본의 source SHA-256을 대조한 Linux 선택 실행은 build/test exit 0이다.
XCTest 126개와 Swift Testing Core 532개, 총 658개가 통과했고 실패·skip은 0개다.
공통 DB 14개에는 실제 Bearer/Basic 인증기·4개 controller 읽기 표면·검색 total/offset·grant/cap 전후·운영 감사 미들웨어를 함께 검사하는 fixture가 포함된다.
archive descriptor의 권한은 공통 DAL fixture로, 기존 서명 URL/streaming 정책은 기존 읽기·감사 route fixture로 확인했다.
실제 S3 bytes와 worker 게시 재인가는 이번 선택 실행의 완료 근거가 아니다.

최초 요청 통합 fixture는 감사 검증 SQL에 잘못된 `actor_id`를 사용해 42703으로 실패했다.
실제 `actor_user_id`로 수정했으며 감사 schema/기대 조건은 완화하지 않았다.
기존 메모리 읽기 fixture는 credential UUID를 고정하고 명시 package 허용을 넣어 기존 status·감사·서명 URL 기대값을 보존했다.
조직 요약/scope만 있고 principal이 없는 경우와 같은 조직의 미허용 package도 거부하는 회귀를 추가했다.

운영 감사 마스킹을 포함한 별도 red 실행에서 `credential:UUID`가 시크릿 필드로 인식되어 UUID를 잃는 실패를 재현했다.
actor label을 `service-account:UUID:credential-id:UUID`로 바꿨고, 마스킹 규칙은 그대로 유지했다.
현재 선택 검사에서 로그/감사 마스킹 뒤 UUID 보존, DB의 actor_user_id NULL, 실제 service-account/credential UUID 보존이 모두 통과했다.
원장: `586-package-access-actor-red-*`, 현재 `586-package-access-green-*`.

이 결과는 #586 전체 필수 검사나 수용이 아니다. 최종 게시 잠금/재인가, grant·credential 관리/회전, 클라이언트·UI·계약, 전체 CI와 자원 회수가 남아 있다.

## 최종 게시·job 접근 선택 검증

기존 구현의 cap 없는 업로드/저장, 업로드 중 grant 회수·서비스 계정 정지 뒤 저장, 미예약 package 생성, 같은 조직 미허용 job 노출·취소를 실제 red로 확인했다.
최초 게시 fixture는 무료/private 요금제에 먼저 막혔으므로 인가 결함 근거로 수용하지 않았다. 공개 package로 분리한 재실행에서 Release/Artifact 생성과 job 상태 변경을 관찰했다. 최초 결과는 .quota-confound로 보존한다.

PublishAuthorization을 예약·서명 material·최종 저장·queue admission·job 조회/취소에 연결했다.
현재 credential 바인딩·상태·scope·grant·cap을 검사하고 최종 transaction에서 user key-share → 정렬 owner share → scope/package → credential parent → membership/team → grant/cap 잠금을 유지한다.
기존 한도·서명 정책 재검사는 보존한다. 신규 package는 명시 bootstrap API/UI를 연결해야 하며 미래 wildcard로 대체하지 않는다. 기존 package만 발행하므로 scope/package 생성 경합 전용 재시도는 제거했다.

queued JSON에 서비스 UUID를 보존하고 기존 Token JSON의 optional 누락은 nil로 디코드한다. worker 최종 저장은 lease 및 identity/coordinates/checksum 일치 후 공통 재인가를 사용한다.
job의 자원 미인가는 404로 숨기고 취소는 queue lock과 최종 resource 재인가 아래에서만 상태를 변경한다.

현재 Linux build/test exit 0, XCTest 135 + Core 532 = 667개 통과, 실패·skip 0개. package DB/codec 23개와 기존 읽기·감사·인증·Redis 검사 포함이다.
실제 PostgreSQL owner lock 대기로 회수 선행 커밋→게시 거부, 게시 선행 잠금→회수 대기 및 다음 게시 거부를 모두 검증했다. 입력 source hash는 현재 작업 트리와 일치한다.
근거: 586-publication-authorization-acceptance.json, 현재 586-package-access-green-*.

전체 fixture·signature/worker/S3·클라이언트·OpenAPI/웹·전체 CI·자원 회수는 아직 미완료다.
worker 실패 감사가 snapshot actorID를 재사용하므로 계정 삭제 뒤 FK 처리와 staging 회수가 중단되지 않는지 실제 검사가 필요하다.
bootstrap/이관과 grant/credential 관리·회전·폐기, 나머지 경합을 끝내기 전 #586을 닫거나 이 중간 상태를 머지·배포하지 않는다.

## Worker 실제 처리·실패 감사·staging 선택 검증

실제 AsyncPublishJob.run(transaction)와 afterRun(outside transaction)을 PostgreSQL 및 메모리 ArtifactStore에서 실행했다.
계정 삭제 후 실패 감사의 actor_user_id FK가 23503으로 실패해 job이 processing에 남고 staging도 정리되지 않는 red를 재현했다.
오류 처리 transaction은 살아 있는 사용자·조직 FK 부모를 job 행보다 먼저 key-share 잠그며, 삭제된 사용자 FK는 nil로 두고 snapshot 라벨을 보존한다.
현재 lease/actor/org/input snapshot이 바뀌면 이전 worker가 실패 상태를 덮어쓰지 않는다. 감사 저장 실패는 계속 전파한다.

큐 행의 organization/actor와 input snapshot 불일치가 기존 구현에서 게시 성공으로 이어지는 red도 두 조건에서 확인했다.
불일치는 저장소 읽기 전에 403으로 거부하며 확인되지 않은 사람의 FK 대신 queued-job UUID 라벨을 남긴다.
worker는 유효 권한을 저장소 읽기 전에 검사하고, 최종 저장에서는 lease 및 org/actor/identity/coordinates/checksum과 잠금 아래 권한을 다시 검사한다.

다음 조건을 실행했다: 인간/서비스 계정의 정상 처리와 byte/checksum·감사 actor, grant 회수와 살아 있는 사용자 FK,
서비스 credential 폐기/만료/계정 정지의 401, 삭제 actor의 401·라벨 보존·staging 정리,
큐 바인딩 오류의 403·가짜 actor FK 부재, 필수 감사 실패 시 transaction rollback과 cleanup 소유권 보존,
첫 staging 삭제 실패 뒤 재시도 및 중복 게시 부재·실제 artifact byte 보존.
현재 권한이 없는 경우와 바인딩 오류에서는 staging open/최종 put 모두 0회임을 테스트 counter로 확인했다.
cleanup의 만료 시점은 주입 가능한 worker clock으로 이동했으며 timeout·기대값을 완화하지 않았다.

Linux build/test exit 0, XCTest 142 + Core 532 = 674개 통과, 실패·skip 0개.
PackageAccessDBTests의 실제 30개 메서드가 실행됐고 그 안의 인간/서비스·3개 credential 상태·2개 바인딩 조건도 각각 실행됐다.
준비 단계의 메서드 수 대조에서 누락 fixture를 발견해 복원한 뒤 실행했으며 누락을 실행 수로 세지 않았다.
실행 핸들 조회가 사라졌을 때에도 원격 프로세스 생존을 확인하고 같은 실행의 결과를 회수했다. 재시작하지 않았다.
근거: 586-package-access-worker-actor-red-*, 586-package-access-worker-bindings-red-*, 현재 green 로그 및 586-worker-authorization-acceptance.json.
입력 source hash는 현재 작업 트리와 일치한다.

이 결과는 실제 S3·서명 전체 경로 또는 #586 전체 수용이 아니다.
bootstrap/이관·grant/credential 관리·회전/폐기 API와 클라이언트/웹/OpenAPI, 전체 fixture·CI·자원 회수는 남아 있다.
공통 관리 API의 후속 구현은 확정한 owner/admin의 일반 package 상속과 기존 owner-only 도메인(서비스 credential 등)을 구별한다.

## 게시와 공개 범위 변경의 잠금 순서 회귀

신규 게시의 owner → 조직 잠금과 기존 공개 범위 변경의 조직 → owner 잠금이 교차하는 회귀를 발견했다.
실제 FluentPublishStore.publish와 FluentSigningStore.changeVisibility를 독립 PostgreSQL 연결에서 겹쳐 40P01 교착을 재현했다.
Team 행 잠금으로 게시의 owner 잠금 이후 지점을 제어하고 실제 team/owner lock wait를 관찰했다. 재시도나 timeout 증가로 통과시키지 않았다.

공개 범위 변경은 호출자 사용자 key-share → owner → 조직 순서로 맞췄다.
호출자 삭제와 감사 FK도 같은 transaction에서 보호하며 기존 owner-only 범위와 한도/확인문구/감사 규칙을 유지한다.
현재 Linux build/test exit 0, XCTest 144 + Core 532 = 676개 통과, 실패·skip 0개.
package DB/codec/worker 31개와 기존 SigningStoreDBTests의 공개 범위 권한·요금제·확인문구·감사 메서드도 실제 통과했다.
입력 source hash는 현재 작업 트리와 일치한다.
근거: 586-package-access-visibility-lock-red-*, 현재 green 로그, 586-visibility-lock-acceptance.json.

이 선택 검사와 worker의 메모리 저장소 검증을 실제 S3·서명 전체 또는 #586 완료로 확대하지 않는다.
bootstrap/이관, grant/credential 관리·회전/폐기 API와 클라이언트/웹/OpenAPI, 전체 fixture·CI·자원 회수는 남아 있다.

## Package bootstrap API 선택 검증

POST /api/orgs/:id/packages를 기존 SessionGuard 관리 경로에 추가했다.
현재 DB의 owner/admin만 생성할 수 있으며 세션·서명 CSRF와 1024 UTF-8 byte JSON 상한을 요구한다.
권한은 본문 수집 전 검사하고, transaction에서 사용자/owner/membership 잠금 아래 재검사한다.
namespace는 정규화·예약 이름·같은 조직 소유를 검사하고 조직 행에서 package 요금제 한도를 직렬화한다.
생성·namespace 점유·필수 감사는 같은 transaction이며 release/grant/credential cap은 생성하지 않는다.

실제 owner/admin 허용, member/비소속의 malformed body 404, session/CSRF, 잘못된 식별자,
본문 413, visibility 생략/null의 private 기본과 Free 403, namespace 충돌/예약 이름, 중복 package,
감사 실패 시 namespace/package rollback 및 기존 credential의 접근 확대 부재를 검증했다.
첫 audit injection은 미들웨어 등록 전 DB를 보유한 store를 사용해 주입이 실행되지 않았다.
등록 뒤 새 store를 만들어 실제 주입 오류 전파와 rollback을 확인했다. 최초 실패 원본은 보존했다.

OpenAPI POST와 request/response schema를 추가하고 실제 pnpm 9.15.4 gen:api로 생성 타입을 갱신했다.
request visibility는 생략/null을 허용하고 private 기본을 문서화했다. generator가 default annotation을 필수 입력으로 만드는 후보는 보존하고,
선택 입력 계약을 유지하는 설명으로 바꿔 재생성했다. generated TypeScript를 수동 보정하지 않았다.
management 타입만 반영했고 registry 타입은 동일하다. 격리 생성 컨테이너·임시 사본은 회수·부재 확인했다.
이 생성 결과는 웹 build/runtime 검증이 아니다.

현재 Linux build/test exit 0, XCTest 147 + Core 532 = 679개 통과, 실패·skip 0개.
PackageAccessDBTests 34개와 이전 auth/read/publish/worker/visibility/Redis 검사를 함께 실행했다.
runtime 입력 source hash는 현재 작업 트리와 일치한다.
근거: bootstrap-red 로그, 현재 green 로그, 586-bootstrap-acceptance.json, 586-bootstrap-genapi-adoption.json.

bootstrap backend/API는 연결됐으나 UI와 credential cap 선택/발급·grant/서비스 계정 관리 경로는 아직 미완료다.
생성된 package의 기존 token 접근은 기본 거부이며, 이 중간 상태를 사용자 준비 완료로 표시하지 않는다.
transfer·cookie private 조회·전체 클라이언트/시안·실제 S3/서명·전체 fixture/CI·자원 회수도 남아 있다.

## Package grant 관리 API 선택 검증

현재 owner/admin의 일반 package 관리 권한을 사용해 subject catalog, grant 목록, 주체별 PUT/DELETE를 연결했다.
member 주체는 현재 Membership UUID이며 user UUID를 임의 변환하지 않는다. 같은 조직의 membership/Team/서비스 계정만 허용한다.
catalog는 이메일·credential 정보 없이 이름/현재 역할/비활성 상태를 반환한다. 비활성 서비스 계정의 grant가 있어도 계정을 재활성화하지 않는다.

관리 변경은 현재 역할을 본문 처리 전에 확인하고 transaction에서 재확인한다.
scope/주체 부모는 SHARE, 변경 대상 package는 UPDATE 잠금으로 없는 grant의 동시 upsert까지 직렬화한다.
현재 publisher는 package SHARE를 유지하므로 실제 관리 회수와도 직렬화된다.
동일 permission PUT과 기존 grant 없는 DELETE는 주체가 현재 조직에 존재할 때만 감사 중복 없이 멱등이다.
다른 조직/부재/미인가는 404, 잘못된 permission JSON은 400, 서명 CSRF는 403, 본문 상한은 1024 byte다.
변경과 필수 감사는 한 transaction이며 package grant는 조직 역할·credential cap을 올리지 않는다.

실제 HTTP owner/admin CRUD, member의 admin grant 보유 시에도 관리 거부/역할 상한 유지,
membership/Team/service-account 교차 조직 ID, catalog 개인정보 최소화, session/CSRF/본문 제한,
create/update/delete의 감사 실패 rollback, 동일 upsert의 1행/생성 감사 1건,
실제 게시 잠금 대기 후 회수 및 다음 요청의 사전 업로드 거부를 검증했다.
표시할 권한 출처는 명시 grant와 조직 역할 상속/credential cap을 구별해야 하며, 명시 grant 목록을 최종 유효 권한으로 오표기하지 않는다.

OpenAPI 4개 operation과 schema를 추가했고 pnpm 9.15.4로 생성한 management 타입을 반영했다.
registry 타입은 동일하며 생성 임시 리소스는 회수했다. schema 생성은 웹 build/runtime 근거가 아니다.
현재 Linux build/test exit 0, XCTest 153 + Core 532 = 685개 통과, 실패·skip 0개.
PackageAccessDBTests의 실제 40개 메서드와 이전 읽기/인증/게시/worker/visibility/Redis 검사를 포함한다.
runtime source hash와 관리 schema/생성 타입 hash를 현재 작업 트리에 대조했다.
근거: grant-management-red, 현재 green 로그, 586-package-grant-acceptance.json, 586-package-grant-genapi-adoption.json.

아직 서비스 계정/credential 발급·회전·폐기와 cap 선택, cookie private 조회/이관,
관리 UI/시안/클라이언트 및 실제 S3/서명·전체 fixture/CI·자원 회수는 남아 있다. #586을 닫거나 중간 상태를 배포하지 않는다.

## 서비스 계정·credential 생명주기 API 선택 검증

현재 owner 전용 session/CSRF API 7개로 계정 생성·이름/정지 변경·목록과 credential 발급·목록·회전·폐기를 연결했다.
인간 로그인이나 조직 역할을 만들지 않으며 발급자가 탈퇴하거나 삭제돼도 조직 소유권을 유지한다.
canonical package scope와 현재 계정 grant 안의 중복 없는 명시 package cap을 요구한다.
키는 기본 30일·최대 90일이고 회전은 기존 scope/cap을 확대할 수 없다.
중첩은 기본 0초·최대 24시간이며 부모의 원래 만료를 늘리지 않는다. 동시 회전은 successor 하나만 만든다.
평문은 성공 응답에서 한 번만 반환하고 저장은 hash만 한다. 목록·감사·DTO 문자열 표현에 평문을 포함하지 않는다.

계정 정지·키 폐기는 같은 주체의 queued 작업만 취소하며 재활성화가 폐기 키를 복구하지 않는다.
상태 변경·큐 취소·필수 감사는 한 transaction이다. 감사 실패 시 전부 rollback한다.
실제 HTTP 회전·축소·중첩·폐기, 교차 조직/계정·member/admin 거부, CSRF,
기간·scope·cap 제한, 발급자 탈퇴/삭제, 감사 실패 rollback과 동시 회전을 검증했다.

Linux build/test exit 0, XCTest 161 + Core 532 = 693개 통과, 실패·skip 0개다.
PackageAccessDBTests 48개를 포함하며 현재 runtime source hash를 작업 트리에 대조했다.
OpenAPI의 7개 operation을 pnpm gen:api로 생성한 management 타입에 반영했다.
registry 타입은 동일하고 생성 임시 리소스는 회수했다.
근거: service-management-red, service-lifecycle-acceptance, service-genapi-adoption과 현재 green 로그.

기존 토큰의 cap 선택·발급자 재인가, cookie private 조회/이관, 관리 UI/시안/클라이언트,
실제 S3/서명·전체 fixture/CI·최종 자원 회수는 남아 있다. 선택 검증은 #586 전체 수용이나 운영 배포 근거가 아니다.

## 기존 Bearer 발급자의 현재 상태 재확인

저장 직전 재인가가 없어 인증 당시 PublishIdentity를 계속 사용하면 부모 폐기·만료·scope 축소,
사용자 역할 강등·부모 사용자 연결 불일치·부모 삭제 후에도 새 토큰이 저장되는 회귀를 격리 DB에서 재현했다.
token-issuer-red는 실제 build exit 0/test exit 1이며 위 6개 상태의 잘못된 발급을 모두 확인했다.
테스트 최초 컴파일 인자 순서 오류와 이후 canonical scope fixture의 narrowing revert 실패는 별도 보존하며 회귀 근거와 구별한다.

FluentTokenStore.create는 queue → 사용자 → 정렬한 owner → 부모 token 순서로 잠그고,
현재 조직/사용자 연결·폐기·만료·org:admin과 요청 scope 상한을 다시 검사한다.
사용자 연결 토큰은 현재 owner 역할도 요구한다. 서비스 credential을 조직 토큰 발급자로 사용하지 않는다.
이 변경은 package cap 선택을 대신하지 않으며 선택하지 않은 package 권한을 자동으로 넓히지 않는다.
실재하지 않는 신원을 주입하던 기존 FluentTokenStoreTests fixture는 실제 부모 토큰으로 정비해야 한다.
수정본은 Linux build exit 0/test exit 0이며 회귀 메서드 1개가 정상 발급과 6개 거부 상태를 통과했다(실패·skip 0).
현재 소스 hash를 실행 fixture에 대조했다. 기존 693개 결과는 앞선 서비스 계정 단계 근거이며 이 수정본의 전체 통과로 재사용하지 않는다.
전체 fixture/필수 검사·CI는 완료 전이고 #586은 열린 상태다.

## 기존 토큰의 명시 package cap 발급·조회

실제 부모 토큰을 생성하도록 FluentTokenStoreTests fixture를 정비했다.
존재하지 않는 token ID나 org:admin만 가진 가상 신원으로 성공을 만들지 않는다.
감사·rollback·동시 폐기·발급/인증/폐기의 기존 10개 테스트가 통과했고,
이후 아래 cap 변경을 포함한 선택 검사에서도 다시 실행했다.

세션 owner 발급과 Bearer 위임 발급에 package UUID/권한 선택을 연결했다.
선택은 현재 조직·요청 scope 안에서 중복 없이 최대 128개다. Bearer 위임은 현재 부모 token의 package cap도 넘을 수 없다.
생략/null/빈 배열은 package 권한 없음이며 현재·미래 패키지 전체로 확대하지 않는다.
토큰·cap·필수 감사는 같은 transaction이며 다른 조직/없는 UUID·scope 초과·중복 cap은 422로 처리한다.
회수된 부모 cap으로 새 자식 cap을 만들 수 없다. 이미 발급한 조직 소유 자식 token의 cap을 부모 token과 같은 객체로 취급하지 않는다.
발급 응답과 목록은 저장한 cap을 반환하며, 목록 cap은 한 번에 조회한다. 평문·hash는 목록에 담지 않는다.

세션 HTTP 발급·목록 반환과 실제 읽기 허용, scope가 넓어도 read cap의 publish 거부,
다른 조직 및 이후 만든 패키지의 접근 거부, Bearer 위임/부모 cap 제거·잘못된 선택의 token rollback을 검증했다.
Linux build/test exit 0, XCTest 124 + Swift Testing 9 = 133개 통과, 실패·skip 0개다.
선택 범위는 cap 회귀 2개와 FluentTokenStoreTests·FluentOrgStoreTests·OrgRouteTests·TokenRouteTests·RedactingLogHandlerTests다.
전체 서버 suite나 CI 결과가 아니다. 전체 테스트 대상은 이 실행에서 빌드했다.
runtime 제품 소스 hash 일치, 되돌림 후 일회용 DB의 제품 테이블 0개와 compiler/test 프로세스 부재를 확인했다.

OpenAPI와 pnpm gen:api 생성 management 타입에 cap 입출력을 반영했다. registry 타입은 동일하다.
생성 타입으로 Next typegen/TypeScript noEmit exit 0을 확인했고 생성·타입 검사 리소스를 회수했다.
이는 pnpm 전체 검사·웹 build/E2E·실제 화면 검증을 대신하지 않는다.
근거: token-cap-red/green, token-cap-acceptance, token-cap-genapi-adoption, web-typecheck 결과와 회수 기록.
최초 HTTP fixture의 조직 store 주입 누락과 목록 매핑의 throwing UUID lookup 컴파일 오류는 별도 보존했다.

웹의 package 선택 UI·시안 및 전체 문서/CLI/MCP 영향 대조, cookie private 조회/이관,
실제 S3/서명·전체 필수 검사/CI·최종 자원 회수·통합/운영 배포는 남아 있다.
CLI/MCP/skills에서 이 관리 endpoint를 직접 호출하는 문자열은 검색되지 않았으며, 이것만으로 전체 영향 없음으로 결론내리지 않는다.
#586은 열린 상태이며 중간 구현을 배포하지 않는다.

추가 token-cap-validation-green은 build/test exit 0, XCTest 1개 통과(실패·skip 0)다.
실제 HTTP의 타 조직/없는 package·scope 초과·중복 cap은 모두 422이며,
앞선 유효 cap 삽입 뒤의 오류와 필수 감사 삽입 실패에서 token·cap·감사 행이 모두 0개임을 확인했다.
제품 소스는 앞선 133개 선택 실행 및 현재 작업 트리와 동일하다. 추가 테스트 소스 hash와 실행 fixture도 일치한다.
이 별도 1개 결과를 전체 suite 통과로 확대하지 않는다. 근거는 token-cap-validation-acceptance와 해당 로그다.

## 조직 패키지 목록의 비공개 인가·영속 UUID

기존 조직 목록은 조직 멤버에게 모든 비공개 패키지를 반환하고 UUID를 생략했다.
org-package-list-red에서 미부여 비공개 노출과 UUID 누락을 재현했다.
현재는 공통 package predicate를 릴리스/서명 메타데이터 조회 전에 적용한다.
공개 패키지 표시와 owner/admin 상속을 유지하고 member의 직접/Team grant, 회수·Team 탈퇴를 반영한다.
반환 ID는 임의 생성하거나 이름에서 유추하지 않고 실제 package UUID를 사용한다.

Linux build/test exit 0, 조직 DB/API 선택 89개 통과(실패·skip 0).
직접 grant/Team 소속 회수·owner/admin·조직 탈퇴·실제 HTTP ID/no-store와 기존 조직 검사를 포함한다.
현재 소스 hash 및 실행 fixture 일치, 되돌림 후 제품 테이블 0개와 native 유휴를 확인했다.
OpenAPI 동작 설명과 생성 타입을 정렬했고 registry 타입은 동일하며 생성 리소스는 회수했다.
근거: org-package-list-red/green, org-package-list-acceptance, org-package-id-genapi-adoption.final.

## 토큰 폼·시안 개정 진행 상태

토큰 폼에 현재 조직의 package UUID 선택, 패키지별 read/publish 커스텀 Select와 최소 scope 합성을 연결했다.
이름/선택/로딩 상태로 발급을 제한하고 선택하지 않은 현재·미래 package를 포함하지 않는다.
권한/세션 상실은 기존 목록·입력·키를 숨기고, 조직별 remount와 요청 generation으로 늦은 응답을 무시한다.
키는 성공 응답 직후에만 표시하고 닫기·화면/조직 이탈 후 복원하지 않는다.
기존 ConfirmationDialog와 Select를 재사용하며 새 의존성·기본 만료 정책을 추가하지 않았다.

토큰 폼 부재의 red 이후 선택 component/dashboard 테스트 18개 통과, 실패·skip 0, Next typegen/TypeScript noEmit exit 0.
현재 소스 hash가 두 실행과 일치하고 해당 임시 container/root/stage 회수를 확인했다.
이 18개는 실제 제품 브라우저·전체 pnpm pipeline·E2E·시각 수용 근거가 아니다.
jsdom의 modal API 부재는 테스트 범위에서 open/close만 보완했고 실제 modal 초점 격리는 Playwright로 별도 검증해야 한다.
이름 도움말이 접근 이름에 합쳐지던 문제는 label/description을 분리해 수정했다.
번역 편집기의 중첩 tokens 위치 오류는 해당 변경만 복구해 편집 전 파일 SHA와 일치함을 확인한 뒤 최상위 tokens만 수정했다.
기존 Team 번역 변경은 보존했으며 모든 TokenLabels가 ko/en/ja에서 해석된다.

Claude Design을 Playwright로 직접 열어 Opus 5.5 Medium→Low를 선택하고 Change effort 확인을 눌렀다.
토큰 화면만 개정하도록 요청했으며 실제 버튼이 Low인 것을 확인했다. 기존 DS·다른 화면을 유지한다.
시안에서 checkbox 선택·권한 dropdown ArrowDown/Enter·초점 복귀·선택 유지와 visible native select 0개를 확인했다.
잘못된 packages:read/publish 표기를 실제 package:read/publish로 고치고 이름 trim·만료 안내를 정돈했다.
콘솔에 기록된 오류는 Claude Design/GetFile 등 제공자 404로 구분하며 전체 오류 없음으로 보고하지 않는다.

작업 ZIP: .design-reference/p2-586/Swift-Registry-586-token-cap-v1.zip
SHA-256: 1c16e42f25fb92e5ec100aac09dd39cf33557b1ee5e8830004aff582effa467b
28개 파일이며 Team 기준 ZIP과 달라진 것은 Swift Registry.dc.html과 .thumbnail뿐이다. DS 파일들은 동일하다.
이 ZIP은 작업본이다. 새 ZIP의 오프라인 runtime·제품 비교·전체 3언어/2테마/390·768·1280 검증 및 위험 상태 검증은 아직 완료 전이다.
근거: token-ui-component-acceptance, token-design-export, token-design-prompt/correction 및 Playwright 기록.
#586의 나머지 관리 UI/인가·문서·S3/서명·전체 CI/통합·배포는 계속 진행한다.

## 토큰 위험 상태·실제 viewport 검증 보완

조회 실패/재시도와 빈 목록을 구분하고 403·404에서 기존 private 목록/입력 숨김,
키 닫기와 조직 remount 뒤 늦은 발급 응답 무시를 component 검증에 추가했다.
기능 기준의 첫 브라우저 19개가 통과한 뒤, 실제 viewport 검사를 추가하자 390px에서 키가 화면 위에 남는 결함을 재현했다.
DOM visible을 실제 화면 안에 보이는 결과로 대신하지 않는다.
좌표 진단은 키 y=-144.64, scrollY=855, active BODY, 복사 버튼 44×44가 화면 위쪽 밖에 있음을 기록했다.

CodeBlock은 선택적인 복사 버튼 ref만 추가해 다른 사용처의 기본 동작을 유지한다.
토큰 발급 성공의 초점은 새 카드 DOM이 반영된 useLayoutEffect에서 처리한다.
터치 제출로 BODY에 초점이 남는 경우를 허용하되, 이후 영역 밖 pointer/focus 이동은 양보한다.
다른 영역으로 옮긴 사용자의 초점/스크롤을 빼앗지 않는 브라우저 조건도 유지했다.
새 토큰 영역의 생성/재시도/초기화/확인/복사 버튼은 44px 영역을 사용한다.
시간 제한·retry·viewport 기대값을 낮추지 않았고, 실패 및 좌표 진단 로그를 보존했다.

전체 웹 테스트에서 온보딩의 중복 package GET 1건을 발견해 이미 읽은 workspace.packages를 재사용했다.
기존 scopes/tokens/packages의 정확한 3개 조회와 자동 token POST 금지 조건은 유지했다.
동시 빌드 중의 선택 테스트 1건 5초 timeout은 보존했으며 통과로 세지 않았다.
최신 순차 전체 실행은 pnpm test의 1004개 통과, 실패·보류 0이다.
초기 Vitest 4 CLI의 미지원 minWorkers 시작 오류는 테스트 0건의 setup 실패로 기록했고,
설치 CLI 도움말을 확인해 maxWorkers=1만 유지했다. 테스트/시간 제한을 바꾸지 않았다.

현재 제품 소스로 pnpm lint/build exit 0과 token 브라우저 19개 첫 시도 통과를 재확인했다.
ko/en/ja × dark/light × 390/768/1280의 18개와 외부 초점 유지 1개다.
명시 cap/최소 scope, custom dropdown 키보드·초점, viewport 안의 새 키,
목록의 원문 제외, 확인 전 DELETE 없음·Escape 취소·폐기/초점 복귀를 포함한다.
현재 source hash가 full unit·build·브라우저 입력과 일치한다.
이 결과는 mock API를 사용하는 실제 Next UI이며 실제 Vapor/S3/운영 성공이나 전체 E2E·CI를 뜻하지 않는다.

## 토큰 시안 v2 오프라인 범위와 남은 정렬

작업 ZIP v2 SHA-256: f9a94c94e02fb3759424f66934142fe4b801c7726237fef615c60853b39b9745
원본은 .design-reference/p2-586/Swift-Registry-586-token-cap-v2.zip이며 기존 Team ZIP 대비 주 HTML·thumbnail만 바뀌었다.
기존 local vendor runtime을 동반한 token-cap-v2-offline 사본으로 외부 통신을 차단해 재현했다.
원본 ZIP 자체가 standalone이라고 주장하지 않는다.
첫 batch는 240초 자원 한도로 15개 통과 뒤 일본어 light 첫 건 중 중단됐으므로 전체 batch 통과가 아니다.
동일 기대값·per-page 대기·240초 자원 제한으로 남은 ja/light 3개를 별도 실행해 모두 통과했다.
서로 다른 18개 locale/theme/viewport ID의 범위를 확인했고 외부 요청·누락 자산·page error 0이다.
시안 캡처 36개와 현재 제품 캡처/trace를 별도로 보존한다. 시안 데이터는 서버 인가 근거가 아니다.

시안의 form padding은 24px, radius 14px이며 390/768/1280 폭은 각각 326/440/952px로 측정됐다.
제품 공통 카드는 globals.css의 16px mobile / 24px desktop 계약을 따른다.
이 계약은 #572 최종 수용(issuecomment-6683003633)에도 명시돼 있으므로 시안의 새 카드 규칙과 대조해야 한다.
AppShell의 전역 preview 안내가 토큰처럼 예시 지표가 없는 화면에도 표시되는 문제와
공통 shell 폭·반응형/여백 차이는 시각 수용 전 정리할 미완료 항목이다.
현재 기능 검증을 완전한 디자인 일치로 확대하지 않는다.

근거: token-current-web-acceptance, full-web-test-result/report,
repo-e2e-tokens-result/report, token-viewport 좌표 진단·실패 이력,
token-browser-captures-onboarding-reuse-receipt, token-prototype-v2-coverage,
token-design-export-v2 및 runtime source/회수 기록.

최신 온보딩 재사용 변경까지 포함해 전체 web unit 1004개·token 브라우저 19개를 다시 통과했다.
실패·보류·브라우저 skip/flaky 0이며 각 browser case는 첫 시도 1회다.
현재 source hash가 두 실행·lint/build 입력과 일치한다.
캡처/trace를 내보낸 뒤 web 검증 container·tmpfs scratch·원격 source root·로컬 stage를 회수했다.
첫 docker rm의 관찰 대기는 만료됐으나 같은 삭제를 반복하지 않았고 Dead→부재를 조회해 확인했다.
그 뒤 원격/로컬 경로 삭제와 부재를 재확인했으며 daemon/러너 서비스를 재시작하지 않았다.
Native Swift/PostgreSQL/Redis와 immutable web SDK/pnpm/browser 도구는 남은 #586 작업의 재사용 자원으로 명시해 유지한다.
시각 정렬·관리 UI/인가·server/S3/서명·전체 E2E/CI·통합/운영 배포가 남아 있으므로 #586 및 goal 완료가 아니다.

## 비공개 패키지 상세·서명 조회 권한 회귀

조직 멤버라는 사실만으로 비공개 패키지 상세·서명 정책·릴리스 서명과 인증서의 사용 패키지 목록을
조회할 수 있던 경로를 격리 PostgreSQL 테스트 2건으로 재현했다. 수정 전 두 테스트는 의도한 권한
단언에서 실패했다. 패키지 조회 공통 함수에 caller를 필수로 전달하고 현재 packageRead 판정을
적용했다. 인증서 사용 목록도 같은 판정으로 필터링한다. owner 전용 변경 권한은 그대로 유지한다.

수정 후 Linux Swift 6.1.3 빌드와 해당 2건·기존 SigningStoreDBTests·SigningRouteTests를 포함한
38건이 통과했다(실패 0, skip 0). 직접 grant의 부여·회수, 공개 전환, owner/admin 상속,
멤버십 삭제, HTTP 404와 private/no-store를 대조했다. 인증서 사용 연결 테스트의 서명 바이트는
인가 fixture이며 실제 CMS 검증의 증거로 사용하지 않는다.

근거: 586-package-access-dashboard-private-red-result.json 및 green-result.json과 각 build/test 로그.
전체 서버 테스트·S3·운영 배포 검증을 대신하지 않는다.

위 수정과 최신 token/package 관리 변경을 모두 포함한 server 입력 해시를 대조한 뒤 기존 확장
회귀 필터를 다시 실행했다. Linux build/test exit 0, XCTest 168건과 Swift Testing 532건으로
합계 700건 통과, 실패·skip 0이다. PackageAccessDBTests 55건 모두 통과했으며 Team·현재 인가·
Bearer/Basic·검색·rate-limit·기존 서명 visibility 검사를 포함한다. 전체 서버 suite 수치가 아니다.
근거는 586-package-access-green-result.json과 build/test 로그이며 직전 결과는
before-dashboard-private-read 사본으로 보존했다.

## 웹에서 접근 상실 후 상세 정보 제거

기존 PackagesManager는 visibility 변경 요청이 401/404로 거부돼도 이전 비공개 상세·버전 링크를
계속 표시했다. 두 응답을 재현하는 테스트는 변경 전 실패했고, 변경 후 해당 정보·검색값·확인 창을
비우도록 수정했다. 조직·역할·언어가 바뀌면 Workspace를 다시 생성하고 언마운트 뒤 변경 응답을
적용하지 않는다. 동시 변경의 중복 제출을 막으며 403 요금제 한도 안내는 보존한다.

PackagesManager와 OrganizationDraftForms의 선택 Vitest 8건 통과, 실패·pending 0, exit 0이다.
새로운 두 테스트는 401/404 뒤 상세 heading·버전 link·dialog 부재와 오류 표시를 확인한다.
jsdom 검증이며 실제 브라우저·Vapor 인증·접근 회수 전파 전체의 근거로 확대하지 않는다.
현재 입력 해시를 확인했고 전용 웹 검증 컨테이너·원격/로컬 stage의 회수를 확인했다.
근거: 586-web-shard-package-access-{red,green}-result/report/owned 및 transport 기록.

패키지 grant·서비스 계정 시안 개정은 같은 Claude Design 프로젝트의 새 대화에서 요청했다.
전송 전 Opus 5.5 Low를 확인했고 모델 변경은 하지 않았다. 현행 DS와 모바일16/desktop24,
768px 접힌 탐색을 요청했다. 586-package-service-design-prompt.md와 request.json에 기록했다.
생성 중인 시안을 최종 ZIP 확보·화면 수용·제품 UI 구현 완료로 표시하지 않는다.

## 패키지 grant 웹 연결 중간 검증

PackagesManager의 조직 owner/admin 상세에 PackageGrantManager를 연결했다. 구성원·팀·서비스 계정은
현재 subject catalog의 UUID로 선택하며, 정지된 주체는 새 부여 대상으로 선택할 수 없다. 직접 grant
목록과 최종 유효 권한 계산을 구분한다. 기존 커스텀 Select·Card·Button·조직 draft guard를 재사용하고
ko/en/ja 문구를 추가했다. 행별 권한 변경·회수 확인·취소·Escape·DOM 반영 후 포커스 복귀를 제공한다.
저장·회수 뒤에는 subjects와 grants를 다시 읽는다. 401/403/404는 패키지 상세·이전 목록·폼을 숨기고,
422는 입력을 보존한다. 네트워크·5xx는 이미 반영된 쓰기일 수 있으므로 재조회 전 변경 폼을 제공하지 않는다.

선택 Vitest 19건·Next typegen/TypeScript 검사가 통과했다. 처음 UI 검증의 2건 실패는 DELETE의
선택 인자 생략과 undefined의 mock 비교 차이였다. 확인 전 DELETE 0건·확인 뒤 1건으로 단언을
보강하고 선택 인자까지 정확히 비교했다. TypeScript가 거부한 Testing Library의 불필요한 exact
옵션도 제거했다(문자열 name의 정확한 일치는 유지). 실패 로그를 보존하고 수정 후 다시 통과했다.
그 단계의 컴포넌트·호출부·테스트·3언어 파일 해시를 두 통과 실행과 대조했다. 이후 제목의 CSS 한
클래스 변경은 아래 가림 보정 단계의 lint/build·브라우저 검증으로 구분한다. 두 검증용 컨테이너와
원격/로컬 stage는 회수 후 부재를 확인했다. 실제 서버 권한·전체 웹 suite의 근거가 아니다.

새 E2E fixture는 세션·조직·패키지별 직접 grant 상태와 CSRF 왕복을 제공한다. PostgreSQL 인가를
대신하는 mock으로 설명하지 않는다. 제품 lint/build는 새 격리 Linux 런타임에서 통과했다.
첫 브라우저 실행은 18개 언어/테마/폭 화면 조합 통과·접근 상실 1건 실패다. 실패는 Next route
announcer와 앱 오류가 모두 role=alert인 선택자 충돌이었다. 앱 main의 전체 오류 문구를 검증하도록
좁혔으며 timeout·retry·기대 동작을 완화하지 않았다. 실패 실행의 PNG 54개·trace 20개를 보존했다.
수정 뒤 전체 19건 브라우저 재실행이 통과했다(첫 시도 각 1회, skip·unexpected·flaky 0, exit 0).
테스트 파일만 갱신했고 제품 빌드 입력 해시는 보존했다. 서비스 계정 UI·전체 필수 검사·실제 API
브라우저·시안 최종 수용·CI는 남아 있다.

근거: 586-web-shard-grant-ui-green-result/report/owned, 586-web-typecheck-result/log/owned,
586-web-e2e-runtime-state/build, 586-repo-e2e-package-access-result와
before-app-main-alert-selector 사본, 586-package-grant-browser-first-attempt-receipt.

### 저장 후 포커스의 고정 헤더 가림 보정

위 기능 통과 캡처를 직접 열어 본 결과 제목 포커스가 실제 고정 헤더에 가려지는 문제가 남았다.
단순 toBeFocused로는 이 조건이 검증되지 않았다. 현재 화면의 sticky 요소 중 제목과 가로로 겹치는
영역의 하단과 제목 상단을 비교하는 단언을 추가했다. ko/dark/390에서 제목 상단20.390625px가
헤더 하단60px보다 위여서 두 시도 모두 실패했다. 기존 공통값 scroll-mt-20(80px)을 해당 제목에만
적용하고 pnpm lint/build를 다시 통과했다. 같은 실제 좌표 검사의 단일 케이스는 수정 후 첫 시도에
통과했다. 이어서 새 좌표 단언을 포함한 전체 19건도 첫 시도에 모두 통과했다(skip·unexpected·
flaky 0, exit 0). 18개 언어/테마/폭 조합에서 저장 후 제목이 고정 헤더 하단 아래에 있음을
확인했다. 직전 기능 통과와 새 가림 재현·수정 검증을 구분하고 실패 로그도 보존한다.

근거: 586-repo-e2e-package-access-focus-result와 red-occlusion 사본,
586-package-grant-focus-runtime-rebuild-result/log, before-heading-occlusion-fix 사본.

최신 가림 보정 실행의 PNG 54개·trace 19개를 내보내고 모두 SHA-256으로 대조했다. ko/dark/390과
en/light/1280의 저장 후 캡처를 직접 열어 제목이 헤더 아래에 보이고 행·컨트롤이 겹치지 않는 것을
확인했다. 전체 시안 일치로 확대하지 않으며 전역 구현/예시 지표 안내와 중복된 로컬 조직 선택은
별도 정렬 잔여다. 586-package-grant-browser-accepted-focus-receipt에 확인한 파일을 기록했다.
근거 보존 후 이번 웹 runtime·tmpfs·원격 source root·로컬 stage를 제거하고 부재를 확인했다.
native Swift/PostgreSQL/Redis와 기존 공개 SDK/pnpm/browser 도구는 남은 #586 작업을 위해 유지한다.
근거: 586-package-grant-browser-runtime-cleanup.json. 서비스 계정 UI와 전체 #586 수용은 아직 남아 있다.

## 패키지 grant 시안 위치 보정과 독립 확인

첫 package-service v1/v2 시안은 새 관리 섹션을 공개 pkgDetail에 넣고 실제 사용자 콘솔 pkgManage의
접근 탭에 구형 예시 2행을 남겼다. 독립 Playwright 여정과 캡처로 결함을 확인하고 수용을 거부했다.
Claude Design에서 Opus 5.5 Low를 확인한 뒤 콘솔 접근 탭으로 옮기고 공개 상세에서 제거하도록 보정했다.
이메일을 제공하지 않는 API 계약에 맞춰 동명이인 구분도 종류·subject ID로 변경했다.

v3 작업 ZIP SHA-256: ff06d08e059769a640c1bbc152385b9ceb31c652c34ea7ae6511f39714f3e37a.
28개 파일 중 token v2 대비 주 HTML만 변경됐으며 DS는 동일하다. 원본 ZIP은 standalone이 아니다.
이전 검증한 로컬 vendor runtime과 URL을 바꾼 support.js를 동반한 사본으로 외부 통신을 차단했다.
3언어·2테마·390/768/1280의 18개 새 컨텍스트에서 콘솔 접근 탭의 섹션과 카드16/24px·반경14px·
버튼44px·가로 넘침 없음·외부 요청/페이지 오류/실패 리소스 0을 확인했다. top/row 캡처 36개를 보존했다.
이는 시안의 배치·geometry 검사이며 모든 위험 상태 동작 검증이나 제품과의 최종 일치를 의미하지 않는다.

별도 ko desktop 확인에서 공개 패키지 상세의 관리 섹션·역할 선택이 없는 것과, member 예시 역할의
주체 선택·grant 데이터가 없는 것을 확인했다. 401 예시를 선택한 뒤 확인된 회수를 실행하면 패키지명·
이전 grant·주체 선택이 숨겨졌다. 403/404·422/5xx·늦은 응답·서비스 계정의 독립 시안 검증은 남아 있다.
로컬 loopback 서버·탭·18개 컨텍스트를 종료하고 포트 부재를 확인했다. 최종 ZIP·서비스 계정 전체
여정 수용으로 확대하지 않는다.

근거: 586-package-service-design-export-v1/v2/v3, placement-correction,
586-package-prototype-v3-coverage/boundaries, local-server 및 실제 캡처.

## 서비스 계정·인증 토큰 UI와 실제 계약 대조

토큰 페이지의 기존 owner 전용 선택을 유지하면서 ServiceAccountManager를 연결했다. 기존 토큰과
서비스 계정은 패키지 목록을 공유하고, 어느 쪽에서든 접근 상실이 확인되면 같은 페이지의 원문을
함께 제거한다. 계정 생성·이름 변경·정지·재활성화, 인증 토큰 발급·회전·폐기와 3언어를 제공한다.
패키지 UUID를 1~128개 직접 선택하고 cap에 필요한 canonical package scope를 자동 구성한다.
계정의 실제 grant가 있다는 뜻으로 조직 패키지 목록을 표시하지 않는다. 각 패키지 권한 관리로
이동하는 링크와 서버의 최종 검증을 안내한다. 기존 토큰의 온보딩 호출에는 새 서비스 UI를 추가하지 않는다.

원문은 성공 응답 뒤 한 번만 표시하며 닫기·조직 변경·접근 상실 뒤에는 다시 표시하지 않는다.
네트워크/5xx는 쓰기 반영 여부를 알 수 없으므로 재조회 전 재시도를 막는다. 422는 입력을 유지한다.
회전은 기존 scope/cap을 유지하며 새 토큰의 수명과 기존 토큰의 중첩 종료를 구분한다. 기본 수명30일,
최대90일이며, 기존 토큰 중첩은 기본 즉시 폐기·1시간·24시간 중 선택하고 원래 만료를 넘기지 않는다.
정지된 계정에서도 이름 변경·인증 토큰 폐기가 가능하며, 재활성화는 회수한 grant와 폐기한 토큰을 복원하지 않는다.

시안 지시에서 서버가 재활성화를 지원하지 않는다고 적었던 내용은 잘못됐다. 실제 disabled:false
경로를 확인하고 수정했다. 서버에 없는 credential 이름 입력도 시안에서 제거하고 UUID로 구분했다.
새 키의 만료를 이전 키 만료에 묶었던 시안도 바로잡았다. migration의 부분 유일 인덱스에 따라
같은 조직의 활성 이름은 고유하고 정지된 이름은 재사용할 수 있다. 충돌한 재활성화는 409로 거부되고
정지를 유지하며, 정지 상태에서 이름을 바꾸고 재활성화할 수 있음을 실제 DB/API로 검증했다.

서버 목록에 hasSuccessor를 추가해 후속 키가 있는 이전 토큰의 회전을 구분한다. 조직 owner 확인 뒤
회전 감사 기록을 일괄 조회하며 원문이나 해시를 반환하지 않는다. 실제 새 키/이전 키의 JSON 값,
발급자 탈퇴·삭제·grant/credential 회수·회전 경합·감사 rollback·동일 조직·CSRF를 포함한 서비스
테스트14건이 통과했다. 새 계정의 빈 토큰 목록도 HTTP로 실행했다. OpenAPI와 pnpm gen:api를 대조했고
registry 생성 타입은 그대로다. 전체 서버 suite나 signed HTTPS 증거로 확대하지 않는다.

초기 UI 검증에서 공통 CodeBlock의 잘못된 prop 때문에 원문이 표시되지 않는 것을 TypeScript와
테스트가 함께 잡았다. 기존 코드블록 사용 방식으로 수정했으며 실패를 보존했다. 공유 접근 상실 뒤
늦은 기존 토큰 응답이 token getter를 읽는 것도 재현했다. 요청 세대와 패키지 조회 세대를 무효화하고
대기/폐기 상태를 정리했다. 수정 후 원문 getter 미접근·작성 중 상태0과 늦은 응답 무시·영역 밖
포커스 보존을 포함한 관련 UI44건이 통과했다. 이어 현재 전체 웹 unit 1029건이 통과했다(실패·pending0).

제품의 3언어·2테마·390/768/1280 18조합과 접근 상실1건, 합계19건 브라우저 검증이 첫 시도에 통과했다
(skip·unexpected·flaky0). 생성→cap/scope 선택→7일 발급→실제 복사값→닫기→새 수명 회전→정지 중 폐기→
재활성화→이름 변경을 검증했다. API는 격리 mock이며 실제 인가를 증명하지 않는다. 첫 probe는 service
세션의 패키지 fixture 누락으로 빈 목록에서 멈췄다. 실제 빈 상태는 올바르게 표시됐고 fixture를
보완한 뒤 같은 timeout/retry로 통과했다. 이후 긴 모바일 이름이 버튼 옆에서 좁아지는 것을 캡처로
발견해 240px basis로 다음 줄 배치를 유도했다. 이 변경 후 기존 토큰19건과 서비스 모바일1건 회귀20건도
첫 시도에 통과했다. 모든 테스트의 실패·제외 범위와 현재 입력 해시는 별도 결과에 기록한다.

최초 일괄 캡처 전송은 60초 관찰 한도에서 실패했다. 테스트를 재시작하지 않고 4MiB/45초 단위의
전송으로 PNG90개·trace19개를 원본 SHA-256과 대조해 보존했다. 전체256MiB 한도를 유지했다.
ko/dark/390 발급과 en/light/1280 이름 변경 캡처를 직접 열었다. 전역 구현/예시 지표 안내 등 최종
콘솔 정렬과 현재 실제 API 브라우저·전체 서버/S3/signed HTTPS·CI·통합/운영 배포는 아직 남아 있다.

근거: 586-package-access-service-ui-contract-green, service-empty-list-green,
586-service-successor/active-name-genapi-adoption, 586-web-shard-service-ui 및 service-auth-loss,
586-service-auth-loss-red-observation, 586-full-web-test-result/report,
586-repo-e2e-service-accounts/probe/credential-regression, 586-service-browser-accepted-receipt,
586-service-browser-accepted-manifest, 586-service-mobile-title 및 shared-auth-loss-runtime-rebuild.

## 서비스 계정 시안 v5 범위

작업 ZIP SHA-256: 540707ad8371f3092bd5335eaf604b38e37a27d9d2b290151c77f07ef8b00d48。
28개 파일 중 v4 대비 주 HTML과 .thumbnail만 변경됐고 DS는 동일하다. 원본 ZIP과 기존 vendor runtime
동반 오프라인 사본을 구분한다. 브라우저 재접속 후 Medium 표시를 발견했을 때 생성 요청은 하지 않았고,
Low를 선택한 뒤 Change effort 확인을 눌러 적용했다. 생성 전과 export 때 Opus5.5 Low를 확인했다.

18개 새 컨텍스트에서 서비스 cap 선택·발급 후 카드16/24px·반경14px·버튼44px 이상·가로 넘침 없음을
확인했다. 원문 카드·문자열·복사 버튼을 함께 viewport 안에서 측정했으며 카드 상단은 약80px이다
(애니메이션/device 반올림1px 허용). 외부 요청·페이지 오류·실패 리소스0, 캡처36개다. 실제 OS 클립보드를
바꾸지 않고 포커스만 검사했다. 단일 ko desktop에서는 이름 충돌409 후 정지 유지, 취소→이름 변경→
재활성화와 만료됐지만 미폐기인 토큰의 폐기를 확인했다. 다른 위험 상태와 전체 시안 회귀/최종 제품
일치를 완료했다고 주장하지 않는다. loopback 프로세스 관찰 핸들이 사라진 뒤 실제 포트 부재도 확인했다.

근거: 586-service-design-export-v4/v5, service-design-api/active-name-correction,
586-service-prototype-v5-coverage/boundaries/local-server와 실제 캡처.

### 전체 서버 실행 환경 복구

최초 전체 실행은 빌드 성공, XCTest 672개 통과·318개 실패, Swift Testing 567개 통과였으나 일회용 PostgreSQL의 384MiB scratch 고갈로 DB가 종료됐다. S3 실제 통합 4개는 통과했다. 이 실행은 전체 수용으로 계산하지 않는다. 실패 로그와 해시를 보존하고 새 격리 DB(1536MiB scratch, WAL 64MiB 목표)로 재실행 중이다. Python 기반 TLS fixture 의존성 누락은 별도 보완 대상이다. 제품 테스트 기대값·권한·timeout을 완화하지 않았다. 웹 일회용 실행 컨테이너와 원격/로컬 staging은 근거를 내보낸 뒤 삭제하고 부재를 확인했다.

### CLI·MCP·스킬 영향 경계

`RegistryCLI/Commands/Login.swift`는 stdin/환경변수에서 받은 credential을 SwiftPM token 인증 설정과 netrc에 전달하며 사람 토큰 접두어로 제한하지 않는다. `mcp/src/tools/api.ts`의 package-info도 비어 있지 않은 환경변수 credential을 Bearer로 보내므로 서비스 credential의 새 접두어 때문에 클라이언트 분기를 추가하지 않는다. 실제 허용 여부는 변경한 서버의 현재 cap·scope·서비스 상태 검사로 결정된다. package-info의 기존 401/404 처리와 응답 스키마는 유지한다. import-request는 mirror:admin 작업으로, 패키지 전용 서비스 credential에 권한을 자동 부여하지 않는다. CLI/MCP에 Team·서비스 계정 관리 명령을 새로 만들지 않았으며 웹/관리 API에서 발급 후 기존 인증 입력을 사용한다. `agent-skills/swiftregistry-xcode-setup/SKILL.md`의 stdin/환경변수 지침도 유지한다. 이 대조는 소스 영향 분석이며 실제 SwiftPM/CLI→서비스 credential 서버 통합 성공을 대신하지 않는다.

### 전체 회귀에서 확인한 호출부 보완

새 DB의 전체 실행은 XCTest 926개 통과·64개 실패·명시적 별도 환경 skip 7개, Swift Testing 567개 통과로 종료했다. 전체 통과가 아니다. 기존 발행·서명·관측·검색·GC fixture의 실제 신원/패키지 cap 누락을 확인했고, 실제 owner·credential·명시적 패키지와 cap을 준비하도록 수정했다. 패키지 생성이 선행되는 현재 계약에서 reserve·잘못된 메타데이터·서명 감사 실패의 rollback은 기존 패키지 수를 보존하고 release/artifact/audit가 추가되지 않는지 검사한다. 공개 read를 검사하는 fixture는 패키지 생성 시 공개 범위를 정한다. 폐기 credential의 큐 상태 조회는 현재 권한 검증으로 404이며, 취소된 DB 행·staging 회수 검증은 유지한다.

첫 집중 실행은 97개 중 91개 통과·6개 실패였다. 이 중 claim 만료의 기존 `PublishStoreError.artifactBusy` 변환 누락은 제품 회귀이므로 복원했다. collector 소유 claim을 삭제하지 않는 기존 검사를 유지한다. 요금제 한도는 명시적 패키지 생성 경로와 업로드 저장량 경로에서 각각 검증한다. 후속 집중 실행과 전체 CI는 아직 수용 전이다.

온보딩 전체 E2E는 패키지 없는 상태에서 권한 선택 없이 토큰 발급을 시도하는 옛 fixture 때문에 두 번째 샤드의 제한에 도달했다. 실패 캡처 48개·trace 6개를 해시로 보존했다. 처음에는 선택지 갱신의 제품 결함으로 추정했지만, 단위 9개 실제 실행으로 기존 controlled prop 갱신과 입력 이름 보존이 정상임을 확인했다. 제품 갱신 코드를 추가하지 않았다. E2E를 새로고침→패키지 선택→발행 권한 선택→명시적 cap POST 순서로 보완한 뒤 온보딩 8개가 실패·skip·flaky 없이 통과했다. 전체 E2E는 1/2/3번째 샤드 136/135/135개 통과, 마지막 샤드 실행 중이다. 전체 수집 목록과 ID 대조 전에는 전체 수용으로 계산하지 않는다.

Python TLS fixture는 단독 준비 확인과 실제 Swift TLS 테스트 1개가 통과했다. 집중/전체 환경에서의 반복 증거와 signed HTTPS CI fixture는 별도이며, 단독 성공을 전체 서버 수용으로 확대하지 않는다.

### 최신 로컬 수용 근거와 CI 경계

- 웹 lint와 전체 Vitest **1,030개 통과, 실패·pending 0**. 전체 Playwright는 **541개 통과, 실패·skip·flaky 0**이며, 수집 목록과 고유 테스트 ID가 정확히 일치한다. 첫 샤드 이후 수정한 파일은 온보딩 단위/E2E fixture뿐이고 첫 샤드에 온보딩 E2E가 없음을 함께 대조했다. API는 격리 mock이며 실제 운영 브라우저 증거가 아니다.
- 서버 두 번째 집중 실행은 140개 중 139개 통과, 검색 fixture 1개 실패였다. 이를 실제 Bearer 인증기·저장 토큰·명시적 package cap으로 보완한 뒤 검색 기능 클래스 **6개 통과**를 확인했다. 별도 `RUN_SEARCH_PERF` 성능 테스트 1개는 skip이며 통과로 세지 않는다. 집중 실행들을 합친 고유 XCTest **145개가 통과**했다. 단일 전체 서버 green 실행이나 실제 CI green을 뜻하지 않는다.
- 최신 복사 소스의 SwiftFormat **0.62.1** 전체 검사에서 463개 중 수정 필요 0개, 도구 skip 2개를 확인했다. 그 뒤 발행 공개 범위·명시적 패키지 생성에 관한 주석만 정정했다. 동작 변경을 추가하지 않았다.
- 일회용 웹 컨테이너·원격 루트·로컬 staging, 서버/신·구 PostgreSQL/Redis/MinIO 컨테이너 5개와 native/S3 staging의 부재를 확인했다. 웹 삭제의 최초 관측 timeout 후 실제 컨테이너 부재를 재조회하고 나머지 경로만 정리했다. 로그·캡처·trace·원본 시안은 보존했다. 공용 기반 이미지와 goal 범위의 재사용 테스트 도구 cache는 실행 컨테이너와 구분해 유지한다.
- 변경 묶음 통합 전후 실제 Linux CI, signed HTTPS CI fixture, 최종 시안 묶음과 후속 P2 수용 대조는 아직 남았다. #586·전체 goal을 완료 처리하지 않는다. 운영 승급·배포를 수행하지 않았다.

### 최종 시안 v8 대조

Claude Design을 Playwright로 직접 제어해 Opus 5.5 Low와 Change effort 확인을 처리했다. 구성원 예시의 조직 역할 3종(owner/admin/member), 실제 초대 선택 2종(member/admin), 팀 grant 설명과 참고용 메뉴 명칭을 정리했다. 새로 들어간 단일 owner 가정은 실제 복수 owner·마지막 owner 보호 계약에 맞춰 제거했다. 팀 관리 이동으로 제목이 고정 바에 가려지는 문제는 구현과 같은 80px 기준으로 보정했다.

최종 원본 ZIP SHA256은 `3734d8be7c13e559faee83ce30b1c9c3eace963e498b53ed6ca111fffc3719d1`이다. 28개 파일 중 본문 HTML·자동 썸네일만 바뀌었고 내장 전역 스타일과 다른 DS/자산은 동일하다. v7 대비 로직 차이는 공용 이동 함수와 Team 이동 호출 두 줄, 템플릿 차이는 팀 제목의 16→80px 스크롤 여백뿐이다. 불필요한 auth 보강은 복원했다.

최종 offline companion에서 4개 표면×3언어×두 테마×3폭의 72개 화면, 실제 팀 이동의 제목 top 79.84375px·H2 초점·히트테스트, 서비스의 실제 demo 요청 401/403/404 후 인간 원문·폼 제거 3개를 확인했다. 72개와 위험 상태 캡처 4개의 해시를 보존했고 대표 390px 이미지를 직접 열었다. 오류 예약 선택만 바꾼 초기 auth 판정은 잘못이었으며, 실제 요청을 보낸 검증으로 정정했다. clipboard는 누르지 않았고 실제 자격 증명/API가 아닌 시안 예시만 사용했다.

원본 ZIP 단독 offline 실행을 주장하지 않는다. 별도 vendor/support companion을 구분하며 support hash는 `11a61e845f43f3625b29227319f61678db17139b3ffbe48e5e63711643f0bb40`이다. 검증용 브라우저 컨텍스트와 로컬 서버 4개의 PID·listener 부재를 확인했고, 원본·companion·필수 근거는 보존했다. 실제 API가 연결된 브라우저·전체 frontend 완전 일치·모든 예시 위험 상태의 전수 검증은 #587의 통합 수용과 구분한다.

### 첫 패키지 생성 경로 보완 — 수용 진행 중

최종 사용 경로 대조에서 패키지 사전 생성 API의 웹 호출자가 없고 토큰 빈 상태의
‘패키지 추가’가 조직 생성 화면으로 연결되는 결함을 발견했다. 기존 `ae6d062`의 CI
성공을 이 경로의 수용으로 보지 않으며 #586을 열린 상태로 유지한다.

조직 생성용 `dashboard/new`는 보존하고, 선택 조직 owner/admin만 접근하는
`dashboard/packages/new`를 추가했다. 패키지 목록·조직 생성 성공·토큰 빈 상태가
준비 화면으로 이어지고, 온보딩의 첫 패키지는 같은 폼으로 준비한다. 생성은
릴리스 업로드와 구분하며 토큰 선택·권한·발급을 자동화하지 않는다. CLI 예제는
준비된 실제 패키지 식별자를 사용한다. 문서의 게시 선행 조건도 함께 맞췄다.

기본 공개 범위는 private이다. 권한·요금제 오류를 public 전환이나 과금으로
우회하지 않는다. 응답 유실·409·서버 오류는 읽기 전용 기존 목록 대조를 거친다.
기존 패키지를 찾으면 실제 공개 범위를 보존하며 401/404는 입력을 지운다.
언마운트된 폼의 늦은 응답은 반영하지 않는다. 이 폼은 기존 CSRF 클라이언트를 사용한다.

신규 회귀 테스트는 원래 구현에서 9개 통과·신규 1개 실패를 확인했고, 수정 후
관련 50개가 통과했다. 별도 라우트의 역할·조직·세션 테스트를 추가한 소스는
lint/타입 검사·Next 빌드까지 통과했다. 전체 단위·브라우저·시안 대조·최신 CI는
별도 결과를 기록하기 전까지 미수용이다. 경로 계약은 신규 1개를 더해 61개다.

### 첫 패키지 경로 검증과 최종 시안

제품 후속 커밋은 `3b463ce`, develop 통합 SHA는
`1059ccc3a2e646c2558d395ecb004db726c7cbc9`다. 해당 push의 CI는
[43025565502](https://github.com/object-so/swiftregistry-io/actions/runs/43025565502)이며
이 단락 작성 시 진행 중이다. 성공으로 선기록하지 않는다.

- 동일 입력 해시의 pnpm 9.15.4 lint·타입 검사·Next 빌드가 통과했다.
- 전체 단위 테스트 1,040개가 통과했고 실패·pending은 0이다. 첫 전체 실행에서
  Team 삭제 후 비동기 초점 복원을 즉시 검사하던 1개가 실패했다. 같은 초점 기대값을
  기존 `waitFor` 기본 제한 시간 안에서 기다리게 했고 제품 Team 로직이나 timeout은
  바꾸지 않았다. 관련 67개와 최종 전체 1,040개를 다시 검증했다.
- 최신 소스의 저장소 Playwright 온보딩 8개가 통과했다. skip·flaky·실패는 0이다.
  3언어·두 테마의 390/1280 화면에서 실제 패키지 POST 이후에만 목록을 반환하는
  격리 mock API를 사용했다. 실제 서버 왕복 증거와 혼동하지 않는다.
- 별도 준비 라우트는 owner/admin 허용, member·외부 조직 거부, 세션 만료 시
  언어 보존을 단위 테스트했다. 패키지 공개 범위와 권한 상한의 서버 검증은 선행
  네이티브 DB/API 근거와 연결하며 UI 숨김만으로 인가를 주장하지 않는다.

Claude Design은 Playwright로 Opus 5.5 Low를 확인해 수정했다. 최종 v12 원본 ZIP의
SHA256은 `f04084198c9a69340a16ecdca8ee547d951db3aad244b1ba2c1e7d209f949f0d`이다. 중간 ZIP과 기존 v8은 덮어쓰지 않는다.
원본 ZIP은 단독 오프라인 산출물이 아니며 고정된 로컬 runtime 동반본을 구분했다.
동반 support SHA256은 `11a61e845f43f3625b29227319f61678db17139b3ffbe48e5e63711643f0bb40`이다.

새 패키지 준비 화면은 v10의 3언어·두 테마·390/768/1280px, 18개 fresh context에서
카드 여백 16/24px·radius14·컨트롤44px 이상·기본 select 없음·긴 식별자 넘침 없음과
실제 demo 생성 후 목록 반영을 확인했다. 외부 통신·페이지 오류·필수 리소스 실패는 0이다.
v11은 설정 버튼의 `pn.goNew`를 `goOnbPublish`로 바꾼 한 곳 외 본문이 v10과 동일하다.
v12는 온보딩 토큰 이름 입력을 패키지 0개 조건 밖으로 옮겼고 새 로직을 추가하지 않았다.
390px의 최종 v12 네이티브 클릭 여정에서 준비 전 입력한 토큰 이름 유지, 패키지 초기
미선택·발급 불가, 직접 체크·게시 권한 선택 후 발급·일회성 demo 원문 표시를 확인했다.
대표 PNG를 직접 열어 확인했으며 클립보드 버튼은 누르지 않았다. 이는 제품 API 증거나
기존 온보딩 전체의 픽셀 일치를 뜻하지 않는다.

문서·fixture 영향 대조에서 로컬 QUICKSTART와 opt-in 실제 API 브라우저 runner가
기존 토큰 선발급 순서를 사용한 것도 수정했다. QUICKSTART bash 블록 16개와
`onboarding-live.mjs`의 구문 검사가 통과했다. 전체 가이드 신규 왕복 및 실제 브라우저
→S3→SwiftPM 재실행은 이 정적 검사나 mock 8개로 충족했다고 표시하지 않는다.
호스트·인증·조직·역할·registry 계약을 합쳐 검증하는 #587의 격리 통합 여정에서
개정 runner를 실행하며, 그 검증 전에는 운영 전환을 수용하지 않는다. 이미 통과한
#586의 개별 DB/API·UI 근거와 전환 통합·배포 근거를 분리한다.

### 2026-11-12 CI 실패 분리와 수용 테스트 보완

최종 후보 `472949e`의 CI 43027056959는 실패했다. 웹 전체 E2E는 540개 통과·1개
실패였으며, 실패는 기존 수용 테스트가 조직 생성 직후 가상의 게시 명령을 요구한 것이다.
현재 계약대로 준비 화면 링크와 선택 조직 ID를 검사하고, 조직 생성만으로 게시 명령을
표시하지 않는지 확인하도록 수정했다. 기대값 삭제·timeout 증가·skip으로 통과시키지 않는다.

같은 실행의 서버·이미지 빌드는 Ubuntu 저장소의 DNS 조회에 실패해 apt 단계에서
종료됐다. 서버 제품 테스트 실패로 집계하지 않는다. 앞선 `1059ccc` 실행에서는
서버·이미지 빌드가 통과했지만 최신 SHA의 필수 CI를 대신하지 않는다. 2026-11-12에
동일 호스트와 고정 Swift 이미지의 새 일회용 bridge 컨테이너에서 두 저장소 DNS 조회가
성공했다. 과거 실패 시점이나 BuildKit·GitHub job 네트워크의 성공을 역추론하지 않는다.
전역 DNS·러너 서비스·게이트는 변경하지 않았고 진단 컨테이너는 삭제·부재 확인했다.
새 수용 테스트 수정 SHA의 CI 결과 전까지 #586은 열린 상태다.
