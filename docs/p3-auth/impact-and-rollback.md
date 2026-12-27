# P3·P4 영향표와 운영자 작업의 재인가·되돌림 기준

[#588](https://github.com/object-so/swiftregistry-io/issues/588), [#595](https://github.com/object-so/swiftregistry-io/issues/595), [#596](https://github.com/object-so/swiftregistry-io/issues/596)의 문서 항목을 모은다. 기준 코드는 `d23ce86`이고 2026-12-25에 읽었다. 시험은 이름과 본문을 확인했으며 이 문서를 쓰면서 실행하지 않았다. 새 정책은 정하지 않는다.

## #588 전체 영향표

하위 기능의 표는 [소셜 로그인 #589](social-login.md#영향과-검증-범위)와 [계정 연결 #590](account-connections.md#인터페이스-영향표)에 있다. 아래는 운영자 인증과 콘솔(#591~#595)까지 합친 표다.

| 면 | 영향 | 근거와 이유 |
|---|---|---|
| API·DTO | 있음 | `/api/operator/auth/*`의 로그인, 초대, 재인증, 동작, 감사, 결제, 릴리스, 공급망 경로다. 경로별 역할은 [역할·동작 표](operator-role-action-menu-api.md)에 있다. |
| OpenAPI·생성 타입 | 있음 | `contracts/openapi/management-v1.yaml`과 `web/lib/api/management.ts`다. `registry-read-v1.yaml`에는 운영자 경로가 없어 영향이 없다. |
| DB migration | 있음 | 운영자 쪽은 `CreateOperatorAccounts`, `CreateOperatorBootstrap`, `AddOperatorAuditReason`, `CreateReleaseQuarantine`, `CreateOperatorPaymentCancellation`, `AllowPendingOperatorPaymentAudit`다. 고객 쪽은 `CreateSocialLogin`, `AddAuthenticationChallengeContext`다. |
| 웹 호출부 | 있음 | `web/lib/api/operator.ts`, `web/lib/operator-host.ts`, `web/components/Operator*.tsx`와 화면 4개([routes.csv](../p2-host-org/routes.csv) R62~R65)다. |
| CLI | 있음 | `swiftregistry admin operator bootstrap`, `recover`, `status`가 있다. 서버에서만 실행하며 같은 일을 하는 HTTP 경로는 없다([최초 등록 계약](operator-bootstrap-contract.md)). 일반 사용자 명령에는 영향이 없다. |
| MCP·skills | 없음 | `mcp/src`와 `agent-skills`에 운영자나 소셜 로그인 코드가 없다. 둘은 레지스트리 토큰으로 읽기 계약을 쓴다. |
| 권한 | 있음 | 운영자 역할 6개를 고객 조직 역할과 분리했다([운영자 인가](operator-authorization.md)). 고객 owner, admin, member의 권한은 바뀌지 않는다. |
| 감사 | 있음 | 운영자 이벤트는 `operator_audit_events`에 추가만 한다. 고객 계정 이벤트는 기존 감사 표를 쓴다. |
| 메일 | 있음 | 운영자 초대가 메일을 쓴다. 발신 설정이 없으면 초대는 503이다. 소셜 로그인은 메일을 보내지 않고, 계정 연결은 새 패스키 등록만 알린다. |
| 테스트 | 있음 | 서버는 `Operator*Tests`와 `ReleaseQuarantineReadDBTests`, 웹은 `web/e2e/operator.spec.ts`와 `web/components/Operator*.test.tsx`다. |
| fixture | 있음 | 서버는 격리 PostgreSQL과 합성 인증기를, 웹은 모의 API와 `admin.localhost`를 쓴다. 실제 인증기와 실제 IdP의 결과가 아니다. |
| 운영 문서 | 있음 | [운영 런북](../operations/runbook.md), [권한 검토 런북 초안](operator-access-review-runbook.md), `ADMIN_ORIGIN`을 전달하는 `docker-compose.prod.yml`과 `infra/caddy/hosts/split.caddy`다. 운영에서 운영자 호스트는 열지 않았다. |

웹 검증은 [`d23ce86` 웹 job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324)이 성공으로 끝났다. 단위 시험 1,352건과 E2E 651건이 통과했고 운영자 화면 E2E 12건이 여기에 들어 있다. 실패와 skip은 요약에 나오지 않았다. E2E는 모의 API를 쓰므로 실제 IdP와 인증기의 결과가 아니다. 같은 커밋의 [서버 job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156)도 성공했다. XCTest 1,117건은 실패 0건과 skip 10건, Swift Testing 807건은 모두 통과다.

## #595 동작별 재인가 시점

로그인한 운영자의 요청은 진입할 때 `OperatorSessionGuard`가 Host와 Origin, CSRF, 세션, 화면 계정 ID를 확인한다. 세션 확인에는 활성 계정, 확인된 이메일, 세션 기한, 회수되지 않은 역할, 현재 RP의 패스키가 들어간다. 이때 잡은 잠금은 처리부에 들어가기 전에 풀린다. CSRF 토큰 발급, 로그인 2개, 초대 등록 2개 경로는 세션이 생기기 전의 요청이라 이 확인을 거치지 않는다. 이 다섯 경로는 `OperatorHostGuard`가 Host를 확인하고, `POST` 네 개는 Origin과 CSRF도 확인한다.

`POST /action`으로 보내는 동작은 아래 순서를 공통으로 지킨다.

1. 진입: 역할을 확인한다.
2. 챌린지: 서명을 검증하기 전에 소비하고 커밋한다. 실패한 증명은 다시 쓸 수 없다.
3. 실행 직전: 업무 트랜잭션에서 계정과 세션을 잠그고 계정, 세션, 허용 역할, 패스키, UV 서명을 다시 확인한다.
4. 커밋 직전: 업무 변경과 감사를 쓴 뒤 증명과 세션의 기한을 다시 확인한다.

| 동작 | 실행 직전에 더 잠그거나 확인하는 것 | 커밋 뒤 외부 호출과 재인가 |
|---|---|---|
| 초대 | 공통 확인 | 메일을 보낸다. 보내기 직전에는 다시 확인하지 않는다. 보낸 뒤 `confirmDelivery`가 초대한 사람의 활성 최고운영자 역할과 패스키, 토큰, 기한을 확인한다. 실패하면 초대를 취소한다. 확인되지 않은 초대로는 등록을 시작할 수 없고, 등록 시작과 완료 때 초대한 사람을 다시 확인한다. |
| 초대 취소 | 초대 행을 먼저 잠근다. 수락, 취소, 만료된 초대는 거부한다. | 외부 호출 없음 |
| 역할 부여·회수 | `operator_bootstrap_state`를 먼저 잠근다. 대상의 활성 상태를 확인하고 마지막 최고운영자는 DB 규칙이 지킨다. | 외부 호출 없음 |
| 감사 내보내기 | 공통 확인. 최대 1,000건을 감사 기록과 같은 트랜잭션에서 읽는다. | 외부 호출 없음. 응답을 보낸 뒤에는 회수할 수 없다. |
| 릴리스 격리·복원 | 릴리스 행을 잠근다. | 외부 호출 없음 |
| 결제 취소 | 결제 시도 행을 잠그고 대기 작업을 저장한다. | 결제사를 조회한 뒤 취소를 보내기 직전에 증명 기한, 세션, 같은 수행자, 최고운영자 역할을 다시 확인한다. 실패하면 보내지 않고 거부로 끝낸다. |
| 미적용 취소 종결 | 접수 뒤 30분과 같은 결제사 자격을 확인한다. | 요청 감사 커밋 후 결제사를 조회만 한다. 미적용으로 종결할 때는 조직별 결제 잠금을 얻은 뒤 같은 트랜잭션에서 계정·세션을 잠그고 수행자·최고운영자 권한과 증명 기한을 확인한다. 기록과 감사를 쓴 뒤에도 기한을 넘기면 롤백한다. |
| 신뢰 발행 활성화 | 등록 행을 잠그고 개정판을 확인한다. | 외부 호출 없음 |
| 공급망 예외 승인 | 후보 행을 잠그고 보고서, 정책, 만료를 확인한다. | 외부 호출 없음 |
| 공급망 예외 회수 | 조건이 맞는 행만 갱신한다. | 외부 호출 없음 |

`POST /action`을 쓰지 않는 요청은 다음과 같다.

| 요청 | 재인가 시점 | 외부 호출 |
|---|---|---|
| CSRF 토큰 발급 | 세션과 역할을 확인하지 않는다. | 없음 |
| 로그인 챌린지 발급 | 세션과 역할을 확인하지 않는다. 챌린지는 Origin과 브라우저에 묶고 5분 뒤 만료된다. | 없음 |
| 로그인 | 챌린지를 먼저 소비한다. 세션을 만드는 트랜잭션에서 계정을 잠그고 활성 상태, 확인된 이메일, 패스키, 회수되지 않은 역할, UV 서명을 확인한다. | 없음 |
| 초대 확인 | 초대를 잠그고 수락, 취소, 만료를 확인한 뒤 등록 챌린지를 발급한다. 운영자가 보낸 초대는 메일 전달 확인과 초대한 사람의 권한도 확인한다. | 없음 |
| 초대 등록 완료 | 챌린지를 먼저 소비하고 등록 서명을 검증한다. 등록 트랜잭션에서 초대와 계정 상태를 다시 확인하고, 운영자가 보낸 초대는 초대한 사람의 권한도 다시 확인한다. 커밋 직전에 기한을 다시 확인한다. | 없음 |
| 재인증 챌린지 발급 | 진입 때 역할을 확인하고 운영자, 세션, Origin, 동작에 묶는다. 5분 뒤 만료된다. | 없음 |
| 감사 조회 | 진입 뒤, 조회 감사와 같은 트랜잭션에서 세션과 역할을 다시 확인한다. | 없음 |
| 결제 요약 | 진입 때만 확인한다. 조회 감사는 같은 트랜잭션에 남긴다. | 없음 |
| 결제 대사 | 진입 때만 확인하고 요청 감사를 남긴다. | 결제사를 조회만 한다. |
| 릴리스, 신뢰 발행 등록, 공급망 후보 조회 | 진입 때만 확인한다. 조회 감사는 없다. | 없음 |
| 자기 계정 조회·로그아웃 | 진입 때 확인한다. 로그아웃은 세션 폐기와 감사를 함께 커밋한다. | 없음 |
| 서버 로컬 최초 등록·복구 | HTTP 세션이 없다. OS 사용자와 DB 역할을 기록하고, 복구 대상이 활성 최고운영자인지 트랜잭션에서 확인한다. | 없음. 링크는 권한이 제한된 파일로 낸다. |

`bf4736d`의 대상 잠금 시험 두 건을 포함한 아래 다섯 건은
[231dbaf 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51750271263/job/159981457753)와
[9101014 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51898738188/job/160457077320)에서 각각 통과했다.

- `OperatorTargetLockDBTests`: `testRoleChangeRechecksAuthorityAfterBootstrapLock`, `testInvitationCancellationRechecksAuthorityAfterInvitationLock`
- `OperatorRealmSeparationDBTests`: `testActionCompletionAfterGrantRevocationIsRejectedAtTheGuard`
- `OperatorPersistenceDBTests`: `testRiskChangesCannotReviveOldSessionsWhenAuthorityIsRestored`, `testDeliveryConfirmationCannotReviveCancelledExpiredOrRevokedInvitations`

### 미적용 취소의 종결과 대사

결제사에서 취소가 확인된 경우에는 세션 회수 뒤에도 이미 발생한 거래를 대사한다. 취소를 다시 보내지 않는다.
같은 참조가 없고 종결 권한을 잃은 경우에는 요청 감사와 대기 작업을 남긴다. 종결 감사는 쓰지 않는다.
유효한 권한이 있는 최고운영자가 작업 ID로 상태를 확인한 뒤 새 패스키 증명으로 종결을 요청한다.

- `OperatorPaymentRouteDBTests.testUnappliedClosureRechecksSessionAfterBillingLock`은 결제 잠금에서 대기하는 요청과 차단한 트랜잭션을 확인한 뒤 세션을 회수한다. 요청 감사 1건, 종결 감사 0건, 취소 제출 0건과 대기 상태를 확인한다.
- `OperatorPersistenceDBTests`의 `verifySubmissionReauthorization`은 결제사 조회 중 세션을 회수한 경우와 새 증명으로 다시 확인한 경우를 나눈다. 두 요청이 서명 횟수 21과 22를 사용한다.
- `OperatorLoginAssertionTests.testEachLoginDenialIsIndependentOfOtherChecks`는 저장값 22에 대해 출처 불일치와 사용자 검증 플래그 누락에는 23을, 재사용에는 22를 넣는다. 같은 서명에서 해당 조건만 맞춘 대조군은 통과해야 한다. 이 시험만으로 DB의 세션 거부와 감사 저장을 확인할 수 없다.

위 두 CI에는 이 후속 변경이 없다. PostgreSQL 회귀와 실제 결제사 대사는 별도 확인 대상이다.
HTTP 요청·응답 형식, DB 스키마, 마이그레이션, 결제사 API, 고객의 청구 금액과 해지 시점은 그대로다.

## #595 되돌림 단계

"중단 담당"은 기존 문서가 이미 정한 역할만 적는다. [#648](https://github.com/object-so/swiftregistry-io/issues/648)에 따라 기존 연락 체계를 유지한다. 전환을 다시 검토할 때 중단 권한자·대리자와 경보 수신을 확인한다. [권한 검토 런북 초안](operator-access-review-runbook.md#승인에-필요한-결정)에 결정할 항목이 있다.

| 동작 | 실행 전 | 민감 쓰기 후 | 구 자격 폐기 후 |
|---|---|---|---|
| 공통 | 취소하거나 5분 만료를 기다린다. 업무 상태는 바뀌지 않는다. 실패한 트랜잭션도 상태를 남기지 않는다. | 응답이 유실되면 다시 보내지 말고 대상 상태와 감사를 먼저 조회한다. | 폐기된 세션, 챌린지, 패스키는 되살리지 않는다. 새 로그인이나 새 등록으로 전진 수정한다. |
| 초대·취소 | 보내지 않는다. | 초대는 취소할 수 있다. 취소한 초대는 되살리지 않고 새로 보낸다. | 이미 등록을 마친 운영자는 역할 회수로 처리한다. |
| 역할 부여·회수 | 대상과 사유를 다시 확인한다. | 반대 동작으로 역할을 맞춘다. | 대상의 이전 세션은 역할을 다시 줘도 살아나지 않는다. 대상이 다시 로그인한다. |
| 감사 내보내기 | 내보내지 않는다. | 전달된 파일은 회수할 수 없다. 내보내기 감사로 범위를 확인한다. | 해당 없음. 자격을 폐기하지 않는다. |
| 릴리스 격리·복원 | 스코프, 패키지, 버전을 다시 확인한다. | 복원으로 되돌린다. 감사는 남는다. 격리를 모르는 이전 API로 되돌리지 않는다([런북](../operations/runbook.md#릴리스-격리와-복구)). 격리와 복원에 따른 목록, 검색, ZIP의 변화는 `scripts/test-release-quarantine.py`가 격리 환경에서 확인한다([수용 원장](../p4-validation/acceptance-ledger.md#598-605-606-607-시험-id)의 `SR-OPS-606-QUARANTINE-WT-01`, `SR-OPS-606-QUARANTINE-CACHE-WT-03`). | 해당 없음. 이미 내려받은 사본은 회수할 수 없다. 격리 전에 발급한 비공개 ZIP의 서명 URL은 60초가 지나면 만료된다. 만료 거부는 저장소 대역으로만 확인했다. 중간 캐시는 응답 헤더를 지키는 공유 캐시 대역으로만 확인했다(같은 원장의 `SR-OPS-606-QUARANTINE-CACHE-WT-01`, `SR-OPS-606-QUARANTINE-CACHE-WT-03`). 운영 Caddy와 CDN, 자체 TTL을 쓰는 캐시는 미확인이다. |
| 결제 취소·종결 | 결제사에 보내기 전에 권한이 사라지면 보내지 않는다. | 되돌릴 수 없다. 조회, 대사, 종결로 결과를 확정한다([런북](../operations/runbook.md#운영자-결제-취소와-결과-확인)). | 결제사 자격이 접수 때와 다르면 종결은 409다. |
| 신뢰 발행 활성화 | 등록 개정판을 다시 확인한다. | 운영자에게 되돌리는 동작 키가 없다. 조직 소유자가 등록을 회수할 수 있다. | 새 등록으로 다시 시작한다. |
| 공급망 예외 | 승인하지 않는다. | 예외 회수로 되돌린다. | 해당 없음. 자격을 폐기하지 않는다. |
| 로컬 최초 등록·복구 | 명령을 실행하지 않는다. | 30분 만료를 기다리거나 명시적으로 재발급한다. 재발급하면 이전 링크는 쓸 수 없다. | 복구를 마치면 이전 패스키와 세션이 사라진다. 새 패스키로만 로그인한다. |

| 상황 | 확인할 신호 | 중단 담당(기존 문서) | P4 인계 |
|---|---|---|---|
| 격리 전환 이상 | 목록, 상세, ZIP 응답과 격리 감사. 배포 전에는 `scripts/test-release-quarantine.py`의 0이 아닌 종료. 이 스크립트는 운영자 화면과 감사를 거치지 않는다. | 보안 담당자 또는 최고운영자. 감사 확인은 감사 담당자 또는 최고운영자([런북](../operations/runbook.md#릴리스-격리와-복구)) | [#606](https://github.com/object-so/swiftregistry-io/issues/606) |
| 결제 취소 결과 불명 | 작업 상태 `pending`, 결제사 잔액과 저장 잔액의 차이 | 최고운영자([런북](../operations/runbook.md#운영자-결제-취소와-결과-확인)) | [#606](https://github.com/object-so/swiftregistry-io/issues/606), [#585](https://github.com/object-so/swiftregistry-io/issues/585) |
| 권한 회수 실패 | 성공 감사 누락, 폐기 대상 세션의 유효 상태 | 운영 보안 담당자에게 전달한다([운영자 인가](operator-authorization.md)). | [#606](https://github.com/object-so/swiftregistry-io/issues/606) |
| 초대, 감사 내보내기, 신뢰 발행, 공급망 예외, 로컬 복구 | 해당 동작의 운영자 감사 이벤트 | 미정(소유자 결정) | [#606](https://github.com/object-so/swiftregistry-io/issues/606) |

## #596 상위 영향표

하위 이슈의 영향 기록을 계층별로 모은다. 각 기록은 적힌 커밋 범위에만 적용한다. 하위 표를 다시 옮기지 않고 링크한다.

| 계층 | 담당 하위 이슈 | 영향 | 영향이 없는 이슈와 이유 |
|---|---|---|---|
| API·DTO | #598, #600, #602, #606 | #600은 공개 카탈로그 조회 `/search/catalog`를 더하고 검색 오류 형식을 고쳤다(`13cc41b`, `eb97024`). #598은 Registry HTTP의 Range와 `HEAD` 처리를 고쳤다([기록](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7457477605)). #602는 발행자 등록, 증명과 SBOM, 정책 판정을 더했다([기록](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7473751956)). | #603, #604, #605는 기존 읽기 계약을 쓴다. |
| DB | #602, #606 | #602는 새 마이그레이션 10개와 순서표를 더했다([기록](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7473751956)). #606은 기존 행을 보존하는 예약 작업 임대 마이그레이션을 더했다([운영 근거](../p4-validation/operations-evidence.md)). | #598은 응답 처리만 바꿔 영향이 없다([기록](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7457477605)). |
| OpenAPI·생성 타입 | #598, #600, #602, #607 | #600은 읽기 계약과 `web/lib/api/registry.ts`에 카탈로그 조회를 더했다(`13cc41b`). #598은 읽기 계약의 검색 `Link` 헤더와 416 응답, 그 생성 타입을 바꿨다(`ff5cbe5`). #602는 관리 계약과 읽기 계약, 생성 타입 2개를 바꿨다. #607의 후보 표에서는 관리 계약만 바뀌었다([기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7474359827)). | #603, #604, #605는 기존 읽기 계약을 쓴다. |
| 웹 | #600, #602, #607 | 공개 카탈로그의 실제 API 연결과 페이지 보정(#600, [기록](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7457562243)), 서명 화면과 공급망 알림(#602), 화면 대조(#607)다. | #598은 기존 계약을 쓰는 호출부라 영향이 없다. |
| CLI | #602, #603 | `signing evidence`를 더했다(#602). 설치와 실제 명령은 [규격 원장](../p4-validation/swift-registry-standards.md#603-cli-설치와-실제-명령)에 있다. | #598은 기존 계약을 쓴다. |
| MCP | #602, #604 | `package-info`에 선택 입력을 더했다(#602). 도구 계약은 [규격 원장](../p4-validation/swift-registry-standards.md#mcp-0142-도구-계약)에 있다. | #598은 기존 계약을 쓴다. |
| skills | #605 | 스킬 6개의 설치, 적용, 제거를 확인한다([수용 원장](../p4-validation/acceptance-ledger.md#598-605-606-607-시험-id)). | #602는 스킬 파일 변경이 0건이다. |
| 문서 | #597, #605, #607 | [규격 원장](../p4-validation/swift-registry-standards.md), [수용 원장](../p4-validation/acceptance-ledger.md), [디자인 산출물](../p4-validation/design-and-closeout-evidence.md)이다. | 해당 없음 |
| CI | #599, #602, #606 | 네이티브 SwiftPM 시험, 스캐너와 스냅샷 검사, 통합 시험 플래그다. | 해당 없음 |
| 운영 | #602, #606 | 스캐너 설정, 경보, 복원, 검색 기준이다([운영 근거](../p4-validation/operations-evidence.md)). | #597은 규격 조사라 운영 설정이 없다. |

기준 시험과 정책 적용 시험의 식별자는 [#596 대조 기록](https://github.com/object-so/swiftregistry-io/issues/596#issuecomment-7506444888)에 있다. #600은 DB 스키마, CLI, MCP, 스킬을 바꾸지 않았다. 뒤이은 페이지 보정 `9eb2f7e`는 공개 웹만 바꿨다([기록](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7457562243)). #601은 비교 조사라 문서 [기능 비교표](../p4-validation/registry-feature-comparison.md)만 더했고 다른 계층에는 영향이 없다([종료 기록](https://github.com/object-so/swiftregistry-io/issues/601#issuecomment-7293160147)).
