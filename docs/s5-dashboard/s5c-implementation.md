# s5c 관측·알림·연동 구현 인계

2026-11-03, `feature/s5c-observe-integrate`. 사용자 위임 범위 1~7의 소스와 회귀 테스트를 작성했다.
빌드·테스트·브라우저 실행·스크린샷 생성·commit·push·브랜치 변경·키 파일 접근·의존성 추가·인프라 변경은 하지 않았다.
수용 검증 전이므로 plan.md의 완료 체크는 변경하지 않았다.

## 동작과 결정

- analytics는 조직 멤버가 읽으며 `transfer_records`의 UTC 일별 행 수·바이트와 패키지·버전별 상위 10건을 반환한다. 빈 날짜는 0으로 채운다. 전송 완료 수치가 아니라 기존 10분 멱등 전송 원장의 링크 발급 수치다.
- 보안 현황은 owner 전용이다. 최신 감사 20건, 현재 조직 멤버들의 활성 세션 수, 폐기되지 않은 조직 토큰, 미서명 비율, 의존성 취약점과 스캔 상태를 반환한다. 토큰 폐기는 기존 `/tokens?org=…` 화면으로 연결한다.
- `OSV_SCAN_ENABLED=true`일 때만 24시간 OSV job을 등록한다. 기존 outbound 금지도 존중한다. `Package.swift` 저장 모델은 `Package.resolved`를 허용하지 않으므로, 아카이브 루트의 선택적 lockfile을 별도 `release_dependency_documents`에 저장한다(1MB). 과거 릴리스에 저장 정보가 없으면 `no_dependency_information`, 버전 없는 Git pin만 있으면 `no_versioned_git_dependencies`다. 패키지 자체 이름으로 조회하지 않는다.
- OSV는 Git URL과 버전을 `GIT` 생태계로 질의한다. 배치 100건, 요청별 10초, 응답별 1MB다. querybatch의 ID를 상세 API로 보강해 실제 summary와 severity를 저장하며 페이지 토큰도 처리한다([공식 batch 계약](https://google.github.io/osv.dev/post-v1-querybatch/), [GIT URL·버전 계약](https://google.github.io/osv.dev/post-v1-query/)). severity가 없으면 `unknown`이며 안전 판정으로 합성하지 않는다.
- owner 웹훅 CRUD, 테스트 큐 적재, 최근 발송 20건 조회를 추가했다. secret은 32바이트 난수를 Base64로 한 번 반환하고, webhook UUID에 결합한 별도 HKDF 도메인의 AES-GCM으로 봉인한다. 수신자는 Base64를 디코딩한 32바이트를 키로 원본 HTTP body의 HMAC-SHA256을 검증한다.
- 발송은 1분 주기, DNS부터 HTTP까지 5초, 리다이렉트·프록시 금지다. 모든 DNS 응답이 공개 IP여야 하며 실제 연결의 DNS를 그 숫자 IP로 고정한다(TLS hostname 검증 유지). 기존 JFrog IP 정책을 재사용한다. 60/120/240/480/960초 간격으로 재시도하고 총 6회 시도 후 실패로 남긴다. 연속 전송 실패 10회면 웹훅을 끈다. 성공하면 연속 실패 수를 0으로 되돌린다.
- 게시 성공 트랜잭션 안에서 `release.published` 이벤트와 발송 outbox를 적재한다. 토큰 7일·인증서 30일 임박은 UTC 날짜마다 한 번, 월 전송 80%·100%는 임계값마다 한 번 발생한다. 기본 이메일은 꺼짐이며 사용자·조직·이벤트별 설정이 켜진 경우에만 mail outbox를 만들고, 실제 발송 직전에도 설정과 멤버십을 재검사한다.
- 미러 관리에는 기존 세션·CSRF 경로 외에 해당 조직의 `mirror:admin` Bearer 인증을 허용한다. Authorization을 제시하면 세션으로 대체하지 않는다. 실제 mutation에서도 토큰의 조직·scope·만료·폐기를 다시 확인한다. MCP는 미러 프로필 생성만 보고하며 실제 수입 완료를 주장하지 않는다.
- 마이그레이션은 `CreateObservation`, `AddMirrorAdminScope` 순서로 레지스트리 끝에 append했다. 새 테이블은 한 트랜잭션에서 생성한다. downgrade는 mirror 스코프 토큰이 남아 있으면 CHECK 복원을 거부하므로 먼저 해당 토큰을 정리해야 한다.

## 파일과 역할

| 파일 | 역할 |
|---|---|
| `server/Sources/RegistryCore/Observation/ObservationEntities.swift` | 취약점·의존성 문서·스캔 상태·웹훅·발송·알림 설정·이메일 outbox 모델 |
| `server/Sources/RegistryCore/Observation/CreateObservation.swift` | 새 테이블·유일키·발송 인덱스·mirror scope CHECK 마이그레이션 |
| `server/Sources/RegistryCore/Observation/ObservationEvents.swift` | 이벤트 중복 방지와 webhook/mail outbox, HMAC·재시도 정책 |
| `server/Sources/RegistryCore/Observation/OSVScanJob.swift` | lockfile pin 해석, 프로토콜 주입, 일별 스캔·결과 교체 |
| `server/Sources/RegistryCore/Observation/ObservationExpiryJob.swift` | 토큰·인증서 만료와 월 전송 임계값 이벤트 |
| `server/Sources/RegistryCore/Auth/TokenHasher.swift` | 별도 도메인의 webhook secret AES-GCM 봉인·복호화 |
| `server/Sources/RegistryCore/Auth/Permission.swift` | mirror scope의 동작·역할 권한 |
| `server/Sources/RegistryCore/Entities/Enums.swift` | `mirror:admin` 열거값 |
| `server/Sources/RegistryCore/Migrations/RegistryPersistence.swift` | 새 마이그레이션 append |
| `server/Sources/RegistryCore/Publish/ManifestExtractor.swift` | 아카이브 루트의 선택적 `Package.resolved` 추출 |
| `server/Sources/RegistryAPI/Observation/ObservationController.swift` | 분석·보안·알림·웹훅 관리 라우트, RegistryAbort 오류 |
| `server/Sources/RegistryAPI/Observation/ObservationStore.swift` | 조직 인가·집계·조회·CRUD·설정 저장 |
| `server/Sources/RegistryAPI/Observation/HTTPOSVClient.swift` | 제한된 OSV HTTP 질의·페이지 처리·상세 보강 |
| `server/Sources/RegistryAPI/Observation/WebhookDeliveryJob.swift` | SSRF 방어 전송, webhook/mail 워커, 운영 job 구성 |
| `server/Sources/RegistryAPI/Mirrors/MirrorAuthentication.swift` | 세션 또는 mirror Bearer 인증과 조직 일치 가드 |
| `server/Sources/RegistryAPI/Mirrors/MirrorController.swift` | 인증 신원에 맞는 미러 스토어 연결 |
| `server/Sources/RegistryAPI/Mirrors/FluentMirrorStore.swift` | mutation 안의 토큰 재검사와 토큰 감사 기록 |
| `server/Sources/RegistryAPI/Publish/FluentPublishStore.swift` | lockfile 보존과 게시 성공 이벤트의 원자적 적재 |
| `server/Sources/RegistryAPI/Routes.swift` | 관측 관리 라우트 등록 |
| `server/Sources/RegistryWorker/RegistryWorker.swift` | 기존 스케줄러에 관측·발송 job 연결 |
| `server/Tests/RegistryCoreTests/EntityTests.swift` | 마이그레이션 순서·scope 수 기대값 |
| `server/Tests/RegistryCoreTests/ManifestExtractorTests.swift` | root lockfile 추출 회귀 |
| `server/Tests/RegistryCoreTests/ObservationTests.swift` | 기본 비활성·pin 해석·HMAC 벡터·봉인·백오프·scope |
| `server/Tests/RegistryAPITests/ObservationDBTests.swift` | 집계·권한·가짜 OSV·멱등·발송·알림·게시·Bearer 통합 테스트 |
| `server/Tests/RegistryAPITests/WebhookTransportTests.swift` | 사설·혼합 DNS 차단과 공개 IP pin 검증 |
| `contracts/openapi/management-v1.yaml` | 신규 관리 API·DTO와 mirror Bearer 계약 |
| `contracts/mcp/import-request.json` | 실제 미러 프로필 생성 도구 설명 |
| `mcp/src/tools/api.ts` | Bearer POST 미러 생성·응답 경계 |
| `mcp/src/index.ts` | importRequest 핸들러 팩토리 연결 |
| `mcp/test/online.test.ts` | POST·권한 오류·교차 조직 응답 회귀 |
| `mcp/README.md` | 구현된 import-request와 설정 안내 |
| `web/app/[locale]/(app)/dashboard/analytics/page.tsx` | 분석 페이지 |
| `web/app/[locale]/(app)/dashboard/security/page.tsx` | 보안 페이지 |
| `web/app/[locale]/(app)/dashboard/webhooks/page.tsx` | 웹훅 페이지 |
| `web/app/[locale]/(app)/dashboard/notifications/page.tsx` | 알림 설정 페이지 |
| `web/components/ObservationDashboard.tsx` | 조직 선택, SVG 막대 차트, 보안 현황, 웹훅 dialog·1회 secret, 이벤트 토글 |
| `web/components/ObservationDashboard.test.tsx` | secret 1회 표시·설정 저장·owner 화면 제한, open 속성을 세팅하는 dialog 스텁 |
| `web/components/AppShell.tsx` | 4개 내비게이션 항목과 활성 표시 |
| `web/components/AppShell.test.tsx` | 4개 경로 회귀 |
| `web/lib/api/observation.ts` | 생성 계약 타입과 기존 세션·CSRF 요청 재사용 |
| `web/lib/api/management.ts` | 관리 OpenAPI에서 재생성한 타입 |
| `web/messages/{ko,en,ja}.json` | 해당 dash 객체의 관측 문구·내비게이션 키만 삽입 |
| `web/e2e/mock-api-server.mjs` | 세션별 관측·웹훅·알림 픽스처 |
| `web/e2e/observe-integrate.spec.ts` | 3언어·다크 1280×900/라이트 390×844, 4화면·웹훅 secret·알림 저장·스크린샷 시나리오 |
| `CHANGELOG.md` | 미릴리스 구현 기록 |
| `docs/s5-dashboard/s5c-implementation.md` | 이 인계 기록 |

## 정적 확인과 미검증

- `git diff --check`: 종료 0.
- `node --check web/e2e/mock-api-server.mjs`: 종료 0. 서버를 실행하지 않았다.
- 3언어 JSON, OpenAPI YAML 파싱과 로컬 `$ref`/security scheme 참조 대조, 이벤트 라벨 키 대조: 오류 없음.
- `pnpm --dir web run gen:api`: pnpm 지정 버전 9.15.4와 현재 11.5.1 불일치로 종료 1. 설치·전역 설정 변경 없이 이미 설치된 `openapi-typescript 7.13.0` 로컬 CLI로 두 계약 타입을 각각 생성(종료 0)했다. registry-read 생성물에는 diff가 없다.
- `graphify update .`: AST 전용 갱신. 기존 미수정 `MirrorStoreDBTests.swift`, `CISnippetGeneratorTests.swift`의 부분 파싱 경고와 미설치 Terraform 파서 경고가 있다. 인덱스는 커밋 대상에서 제외한다.
- 서버·웹·MCP 컴파일, 단위·DB·E2E 테스트는 실행하지 않았다. 발견·실행·실패·skip 수와 실제 UI 대조·스크린샷은 모두 미검증이다. 테스트 환경은 기존 `RUN_DB_INTEGRATION_TESTS=1`의 일회용 DB 규칙을 따른다.
- 실제 OSV 응답, SMTP/SES 수신, 외부 HTTPS 서버에서 TLS·DNS pin·5초 제한·리다이렉트 차단의 실행 증거는 없다. 주입 가짜와 정적 소스만 작성했다.
- 외부 전송은 DB 커밋과 분산 트랜잭션을 만들 수 없어, 전송 후 프로세스 중단·트랜잭션 rollback이면 재전송될 수 있다. 수신자는 `X-SwiftRegistry-Delivery`로 멱등 처리해야 한다. 이메일도 같은 한계가 있다.
- webhook 봉인 키는 기존 token pepper에서 도메인을 분리해 파생한다. pepper 교체 시 기존 봉인 secret의 복호화 가능성을 보존하거나 재봉인해야 한다.
- 디자인의 CI 캐시 적중률·절약 시간·보안 등급 등 근거 없는 수치는 추가하지 않았다. 알림은 요청한 이벤트별 이메일 설정으로 구현했다.
- 기존 `.gitattributes`, `.serena/project.yml`, `.playwright-mcp/` 사용자 변경은 보존했다. 운영·공유 리소스는 생성하지 않았다.

## 검증 후 되돌리기

소스 변경은 이 파일 목록의 diff 단위로 되돌릴 수 있다. 기존 사용자 변경에 reset/restore를 적용하지 않는다.
아직 DB 마이그레이션·배포를 실행하지 않았으므로 실제 데이터 되돌리기는 없다. 추후 DB를 되돌릴 때는
mirror scope 토큰을 먼저 정리하고 마이그레이션을 역순으로 적용한다. 기존 봉인 키·운영 데이터는 삭제하지 않는다.
