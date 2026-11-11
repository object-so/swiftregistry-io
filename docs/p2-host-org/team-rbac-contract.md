# Team·패키지 권한·서비스 계정 계약 (#586)

상태: 코드 실측과 구현 전 계약 초안. 기준 `a2d0c6d282b888e0c78e1d9bb62368fedcfc3b0e`.
이 문서는 신규 엔티티·API·인가 구현이나 DB 경합 검증을 완료했다는 증거가 아니다.
상위 결정은 [호스트·권한 계약](host-contract.md)의 공통 조직·리소스·권한 결정표다.
외부 선례와 자체 정책 제안은 [공식 자료 조사](team-rbac-primary-research.md)에서 구분한다.

작업 트리에서는 Team/TeamMembership, `CreateTeams` migration과 owner 전용 관리 API 7개를 작성 중이다.
아래 현재 구현 표는 **기준 SHA**의 실측이며 이 미검증 변경을 포함하지 않는다.
격리 Linux에서 변경 전 테스트 4개의 테이블 부재 오류를 확인했고, 변경 후 Team DB/store/HTTP 8개와 Core 3개가 통과했다.
기존 owner 보호·동시 강등·admin 거부·강등 후 재인가 테스트 4개도 현재 migration에서 통과했다.
Team 이후 package grant·서비스 계정·전 경로 재인가·UI와 전체 검증은 미완료다.
Team 웹 연결과 시안 대조의 중간 근거는 [웹 정렬 기록](team-web-alignment.md)에 별도로 정리한다. 실제 API 브라우저와 전체 #586 수용은 아직 남아 있다.

## 현재 구현과 갭

| 면 | 코드에서 확인한 현재 동작 | 필요한 변경 |
|---|---|---|
| 조직 소속 | `Membership.swift:5-55`: user/org 관계, owner/admin/member, 두 ID의 유일 조건 | 기존 관계와 세 역할 보존 |
| Team | `web/app/[locale]/(app)/team/page.tsx:34-67`: 조직 구성원과 조직 초대 조회 | 조직 소속과 독립된 Team 및 TeamMembership |
| 이름이 비슷한 migration | `CreateAccountTeamSecurity.swift:8-55`: 조직 초대·TOTP·복구 코드·패스키·인증 challenge만 생성 | 이 migration을 독립 Team 구현 근거로 사용하지 않음 |
| migration 등록 | `RegistryPersistence.swift:7-63`: Team·package grant·서비스 계정 migration 없음 | append-only migration과 실제 전후 비교 |
| 라우트 등록 | `Routes.swift:90-116`: 조직·토큰·인증·기존 도메인 controller. 독립 Team/서비스 계정 controller 없음 | 같은 조직 하위 관리 API 및 서버 인가 |
| 역할·scope | `Permission.swift`: 역할 상한과 scope 계층의 교집합 | package grant는 추가 제한이며 기존 좁은 도메인 조건 보존 |
| 일반 토큰 | `FluentOrgStore.createTokenAsOwner`, `FluentTokenStore.create`: 조직 ID로 생성, 사용자 ID는 지정하지 않음 | 기존 조직 토큰과 독립 서비스 주체 구분 |
| 토큰 schema | `Token.swift`: org/user 중 적어도 하나, 사용자 FK도 허용 | 실제 과거 데이터의 형태를 조회 전 추정하지 않음 |
| private read | `ReadIdentityMiddleware.swift:42-48`: 유효 token의 read scope로 조직 ID 집합 구성. `ReadAuthorization.swift:10-18`: visibility와 조직만 전달 | 패키지별 제한에는 package ID를 판정 경로까지 전달해야 함 |
| 검색 SQL | `FluentPackageSearch.swift:61-97`: 조직 단위 visible CTE에서 결과와 total 계산 | package 제한은 LIMIT/OFFSET·total 계산 전에 같은 visible 집합에 적용. 응답 결과만 사후 필터링하지 않음 |
| public read | 무효·없는 credential도 익명 public 읽기 허용. private은 부재와 같은 응답 | 공개 패키지의 기존 익명 접근 보존 |
| publish | `FluentPublishStore`: 조직 귀속·서명 정책·quota 검사. `PublishJobs.reauthorize`: 실행 시 token 재조회, user ID가 있을 때 membership 재조회 | 새 주체 상태·package grant·credential cap을 최종 쓰기 시 재확인 |
| owner 변경 | `FluentOrgStore.authorizeOwnerLocked`: 조직 owner membership 행들을 정렬해 잠금 | 기존 보호를 보존하고 동시 제거·강등 테스트. 조직 행을 잠근다고 오기하지 않음 |
| 운영자 | 현재 조사한 도메인 모델·management 계약·라우트에 별도 platform operator 권한 없음 | P3 책임. 조직 admin을 플랫폼 운영자로 승격하지 않음 |

위 부재 판정은 기준 SHA의 production 모델·migration 등록·라우트 등록·관리 계약을 대상으로 한다.
테스트 이름, 시안, 문자열의 `team` 출현은 독립 엔티티 존재의 근거가 아니다.
운영 DB의 잔존 수동 schema나 운영 계정은 조사하지 않았다.

## 인가 결정표

패키지 작업은 현재 주체 상태, 동일 조직 관계, 역할 상한, package grant,
credential 상한, plan·보안 정책, 해당 store의 더 좁은 검사를 모두 통과해야 한다.
발급 당시 snapshot이나 UI의 조직 선택은 인가 근거가 아니다.

| 상황 | 결과 |
|---|---|
| 같은 조직의 direct allow와 여러 Team allow | 해당 패키지·행동에 한해 합집합 |
| Team A의 publish 회수, Team B의 publish 잔존 | publish 유지. 남은 권한 출처를 표시 |
| Team grant가 org admin/billing/operator 행동 요청 | 거부. package grant는 조직 역할을 만들지 않음 |
| member가 package admin grant 보유 | 역할 상한 때문에 관리 행동 거부 |
| owner/admin, package grant 없음 | 기존 일반 package 역할 상속. 토큰·plan·보안 거부는 우회 불가 |
| owner, billing/SSO/mirror 관리 | 각 기존 owner·plan 조건을 별도로 적용 |
| 다른 조직 ID, 소속 제거, 정지 주체, 만료·폐기 credential | 최종 거부. 다른 allow로 복구하지 않음 |
| 새로운 member/Team/서비스 계정, grant 없음 | private package 접근 거부 |
| public package 익명 read | 기존 공개 접근 허용. grant 미보유와 공개 범위를 혼동하지 않음 |
| 최종 유효 인간 owner 제거·강등 | 원자적으로 거부. 서비스 계정은 owner 수에 포함하지 않음 |

초기 모델은 allow-only다. 명시적 deny ACL, 중첩 Team, 저장소 권한 상속은 추가하지 않는다.
grant 회수는 한 경로의 제거이며 모든 허용 경로의 제거와 구별한다.

## 관계와 동일 조직 제약

- Team은 하나의 조직에 귀속되고 이름은 해당 조직 내에서만 유일하다. 표시 이름을 외래키로 쓰지 않는다.
- TeamMembership은 전역 user ID 대신 현재 조직 Membership을 참조한다. 조직 탈퇴 후 같은 사용자가 재가입해도 과거 관계가 부활하지 않는다.
- direct package grant도 현재 Membership을 참조한다. Team grant와 서비스 계정 grant는 각각 실제 주체 ID를 참조한다.
- 패키지 소유 조직은 현재 `Package → PackageScope → Organization`으로 결정한다. 요청의 org ID만 보고 소유권을 인정하지 않는다.
- 외래키 존재 검사만으로 동일 조직이 보장되지는 않는다. 복합 유일 키·복합 FK 또는 같은 강도의 DB 제약과 transaction 검사가 필요하다. 실제 DDL과 교차 조직 insert 실패를 검증한 후 방법을 확정한다.
- Team/패키지/소속 삭제 시 연결 grant를 제거한다. 같은 이름으로 재생성해도 새 UUID에 과거 grant를 연결하지 않는다.
- 패키지 생성의 bootstrap은 owner/admin의 기존 생성 권한으로 시작한다. 새 member/서비스 계정이 아직 없는 패키지 이름에 임의로 권한을 만들지 못한다.

## 기존 권한 보존 migration

1. schema 추가만으로 기존 credential에 새 scope나 역할을 주지 않는다.
2. 기존 인간 membership·패키지의 실제 접근을 인가 경로별로 대조해 호환 grant를 만든다. 현재 미확인인 접근을 전체 허용으로 추정하지 않는다.
3. 호환 grant는 migration 시 존재한 주체·패키지의 UUID 쌍에 한정한다. 미래 member/Team/패키지에 적용되는 wildcard를 만들지 않는다.
4. 기존 조직 소유 token은 새 서비스 계정으로 이름만 바꾸지 않는다. 현재 발급 경로와 기존 token scope를 유지하되 신규 제한을 적용할 전환 절차를 명시한다.
5. user-bound 과거 token이 있으면 별도 fixture로 검증한다. 일반 발급 경로가 org-only라는 이유로 과거 user-bound 행을 없다고 가정하지 않는다.
6. 전후 허용 집합은 `after ⊆ before`이며 보존 대상으로 합의된 기존 접근은 동일해야 한다. 신규 주체·자원은 위 기본 거부를 따른다.

기존 멤버가 이후 새 패키지에도 자동 접근하는 동작과 새 리소스 기본 거부는 동일하지 않다.
따라서 기존 조직 전체에 영구 wildcard를 부여해 이 차이를 숨기지 않는다. 실제 영향은 전후 fixture와 안내에 명시한다.

## 조직 소유 서비스 계정

서비스 계정은 조직에 속한 자동화 주체다. 관리·발급한 사람과 다르며 인간 로그인 세션이나 operator 역할을 갖지 않는다.
발급자 탈퇴 시 조직 소유권은 유지한다. 발급자가 알고 있을 수 있는 credential은 현재 조직 관리자가 회전·폐기한다.

구현 정책안은 기본 수명 30일·최대 90일, 회전 시 최대 24시간의 구/신 중첩이다.
이는 npm/SwiftPM의 필수 규약이 아닌 자체 제안이며 서버 validation·테스트·UI 안내를 함께 확정해야 한다.
수동 폐기·계정 정지·조직 삭제는 중첩 기한보다 우선한다. 회전은 기존 scope·package cap을 확대하지 않는다.
관리·회전은 현재 owner 권한을 기준으로 시작해 기존 owner-only token 관리보다 넓히지 않는다.

credential은 원문을 한 번만 반환하고 hash만 저장한다. 감사에는 service-account ID·credential ID·발급자 ID를 구별해 기록한다.
표시 이름을 유일 actor 키로 쓰지 않으며 원문·Authorization·Cookie는 기록하지 않는다.

새 서비스 계정 credential을 기존 org-only Token 행에 저장하면 구버전 서버가 새 제한을 무시할 수 있다.
별도 저장소·명확한 credential 형식으로 구버전이 새 credential을 거부하게 하는 방안을 우선 검토한다.
그러나 이것만으로 구버전의 기존 인간 package ACL 우회까지 막을 수는 없다. 새 ACL 적용 이후 구버전 바이너리로의 단순 rollback은 안전한 복구가 아니다.

## API·클라이언트 영향과 구현 순서

| 면 | 도달 범위·검증 |
|---|---|
| DB/Core | Team·관계·grant·서비스 주체·credential, 동일 조직 제약, 삭제·재가입·동시성·migration fixture |
| API/store | 조직 하위 관리 API, 직접 API ID 변조, 읽기·쓰기·발급·회전·회수의 현재 인가 |
| registry read | 검색·목록·metadata·manifest·archive·identifier가 같은 package 판정 사용. 검색 결과 건수·페이지네이션도 미인가 존재를 노출하지 않음 |
| publish/jobs | 예약·최종 저장·비동기 실행 재인가. 상태·취소도 동일 조직만이 아니라 package/credential 제한 검사 |
| 서명 URL | 이미 발급한 URL은 만료 전 회수되지 않을 수 있음. 발급 전 현재 grant 검사와 기존 URL TTL을 별도 기록 |
| OpenAPI/DTO | 새 관리 계약·오류·안전한 actor 유형, 생성 타입과 실제 응답 대조 |
| 웹 | 조직 구성원과 Team 화면 구별, 커스텀 드롭다운, 권한 출처·빈 상태·회수 오류. 숨김은 서버 인가 증거가 아님 |
| CLI/MCP/skills | 새 관리 기능 노출 여부와 기존 명령 오류 계약 대조. API가 생겼다는 이유로 CLI/MCP 구현을 주장하지 않음 |
| 운영/복구 | schema 추가 전 백업·전후 검사. 새 ACL 적용 후 구버전으로 돌아가 권한을 넓히지 않는 복구 경로는 #587 연결 |

진행 순서: 현재 경로·호환 집합 확정 → 정책/DB 실패 fixture → 최소 Core/store/API → read/publish/job 전 경로 →
OpenAPI·웹·클라이언트 → 전체 필수 검사·격리 통합 → 시안/화면 대조 → Linux CI 수용.
각 단계의 미완료를 문서나 이슈 닫힘으로 대체하지 않는다.

SwiftPM은 같은 registry host에서 조직별 credential을 자동 선택한다고 가정할 수 없다.
공식 upstream main의 Keychain/netrc 조회 단위 차이는 조사 문서에 기록했다.
이를 해결하려고 서비스 계정을 다른 조직까지 확장하지 않으며 지원 툴체인 실측은 별도 필요하다.

## 필수 거부·경합 검증 ID

| ID | 입력·행동 | 예상 |
|---|---|---|
| F01 | org A 주체 + org B의 Team/package/credential ID | 목록·상세·변경·삭제·회전 거부 |
| F02 | member + package admin grant/token admin | 역할 상한 위의 관리 거부 |
| F03 | 두 Team allow, 한 경로 회수 | 다른 유효 경로만 유지; 모두 회수하면 다음 요청 거부 |
| F04 | 소속 제거 → 같은 user 재가입 | 과거 Team/direct grant 부활 없음 |
| F05 | Team/package 삭제 → 같은 이름 생성 | 과거 grant 재연결 없음 |
| F06 | 마지막 owner들 동시 제거·강등 | owner 0명 상태 불가; 실제 DB 경합 실행 |
| F07 | credential 만료/폐기 또는 서비스 계정 정지 | 다음 private read/publish/job/status/cancel 거부 |
| F08 | 발급자 탈퇴 | 서비스 계정 소유 조직 유지; 퇴사자의 관리 권한은 소멸 |
| F09 | 회전 중 기존 key 폐기·중첩 기한 도달 | 기존 key 거부; 새 key cap 확대 없음 |
| F10 | 발행 예약 후 grant 회수 | 최종 저장·worker 재인가 실패, 아티팩트/임시 자원 정리 |
| F11 | migration 전후 동일 role/action/package/org/token 행렬 | 기존 보존 집합 동일, 새 허용 없음 |
| F12 | UI 직접 URL·비표시 버튼의 API 직접 호출 | UI와 무관하게 서버가 현재 권한 검사 |
| F13 | 익명/무효 key + public/private 패키지 | public 기존 허용, private 존재 비노출 |
| F14 | 새 credential로 구버전 서버 요청 | fail closed. 새 ACL을 무시하는 rollback 승급 금지 |

이 표는 실행 예정 계약이다. 각 실행은 SHA·도구 버전·입력·실행 수·실패/skip·증거 경로·자원 회수 기록을 추가해야 한다.

## Team 기초 구현의 현재 검증 경계

Swift 6.1.3 / Linux x86_64, PostgreSQL 16.15의 소유한 일회용 환경에서 `swift build --build-tests`가 성공했다.
`TeamAccessDBTests` 8개와 `TeamTests` 3개, 기존 `FluentOrgStoreTests`의 owner 불변식 4개가 각각 선택 실행되어 모두 통과했다.
이는 Team 관계·관리 API의 기초 검증이며 위 F01~F14 전체나 서버 전체 suite 완료가 아니다.

변경 전 실패 확인은 production 소스를 기준 SHA로 유지한 별도 사본에서 수행했다.
처음의 테스트 import 누락은 컴파일 오류로 보존하고 제품 회귀로 세지 않았다.
이후 SQLSTATE만 기록해 4개의 실제 `42P01` 오류를 확인했다.
변경 후 최초 실행에서는 legacy granular token fixture가 기존 scope down-migration을 막았다.
조직에 한정된 fixture token을 검증 후 정리하도록 수정했으며 scope 제약이나 기대값을 완화하지 않았다.
추가 owner 검사에서 잘못된 필터로 선택된 0건 실행도 수용하지 않고 SwiftPM 식별자 구분자를 고쳐 4건을 실제 실행했다.

`pnpm 9.15.4 --dir web run gen:api`는 별도 network-none·비-root·read-only 도구 환경에서 성공했다.
openapi-typescript 7.13.0의 결과는 Team 경로 4개·동작 7개·관련 schema의 추가만 포함한다.
기존 registry 생성 타입은 동일하며 management 생성 타입만 반영했다. 웹 lint/build/E2E 증거는 아직 아니다.

Claude Design은 Playwright로 Opus 5.5·Low를 확인한 후 Team 시안을 개정했다.
Team 기초 보완본 원본 ZIP SHA-256은 `b37d431841936205532df891f6db7a94d577ec231cf5bcd0898c8596e1965a96`이다.
최초 Team 개정본 대비 main HTML과 thumbnail만 달라졌고 나머지 26개 항목은 동일하다.
이 ZIP은 #586 최종 시안이 아니며, runtime 동반 번들을 구성했다는 사실도 오프라인·키보드·모바일 검증 완료를 뜻하지 않는다.
편집기에서 콘솔로 직접 화면을 이동한 관찰은 일반 포인터 클릭 성공으로 세지 않는다.

현재 변경은 작업 트리에 있으며 아직 커밋·develop CI·머지·운영 배포를 수행하지 않았다.
일회용 코드 생성 컨테이너·소스 사본·SDK builder는 정리했고, 같은 #586의 후속 검증에 사용할
Swift/DB 컨테이너·웹 SDK·패키지 매니저 사본은 소유 식별자와 함께 유지한다. 이슈 수용 전에 재사용 후 회수·부재 확인이 필요하다.
