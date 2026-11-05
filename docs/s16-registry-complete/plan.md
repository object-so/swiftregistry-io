# s16 Registry 명세 전체 구현 플랜

작성일: 2026-11-05. 상태: 페르소나 평가 반영본(승인 대기).

## 페르소나 평가(korean-persona → /codex:rescue)

a28d0bdf 반대론자, cfaf8f08 원칙주의자, 51d961dc 실행가, 6e7feaae 외부인, 16a081e7 확장가. 모든 지적을 Registry.md·SE-0536 원문과 대조해 확인했다.
반영: 검색 응답 `results`·identity 중복 금지·고유 패키지 `total`(5명 공통), 입력 정제·길이 상한·rate limit, scope·author 부분 일치로 D4 정정, 비동기 상태별 응답(202/301/4xx)과 `DELETE` 취소, 큐 상한·멱등·재시작 재개, pg_trgm 권한 확인과 마이그레이션 순서, 검증 명령 경로, 400 원인 detail, 처음 쓰는 사람용 안내(F8), 규모 측정(EXPLAIN·p95).
미반영: 없음.

## 목표

현행 SwiftPM Registry 서비스 명세(`swift-package-manager/Documentation/PackageRegistry/Registry.md`)와 SE-0536(검색)에서 서버가 맡는 기능을 선택 사항(MAY)까지 모두 구현한다.

## 대조 결과(2026-11-05, 6e5ac8a)

| 영역 | 상태 | 근거 |
|---|---|---|
| SE-0292 읽기(목록·메타데이터·manifest·zip·identifiers) | 구현 | `Read/PackageController.swift`, `ManifestController.swift`, `IdentifiersController.swift` |
| SE-0321 PUT 게시(201·409·413·422) | 구현 | `Publish/PublishController.swift` |
| SE-0378 POST /login | 구현 | `Publish/LoginController.swift` |
| SE-0391 서명(source-archive·metadata 서명, 서명 헤더) | 구현 | `PublishController.swift`, `PackageController.swift:264` |
| 게시 metadata 저장·반환 | 미구현 | `PackageController.swift:128` `metadata: EmptyObject()` |
| GET /availability | 미구현 | 라우트 없음(404) |
| GET /search | 미구현 | 라우트 없음 |
| Basic 인증 게시 | 미구현(MAY) | `AuthGuard.swift:84` Bearer만 |
| 202 비동기 게시 | 미구현(MAY) | 항상 동기 201 |
| Rate limit(3.4) | 구현 | 명세는 429 + `Retry-After`만 정의, 이미 충족(RateLimit-* 헤더는 명세에 없음) |
| 목록 `canonical`·`alternate` Link | 미구현(예시 항목) | `latest-version`만 |

클라이언트 전용 제안(SE-0226·0291·0325·0387·0450·0500·0534·0535·0549, 환경변수 인증, mirror)과 채택 전 초안(mTLS: SE PR #3530, SwiftPM PR #10578 Open)은 범위 밖이다.

## 사용자 결정(2026-11-05 AskUserQuestion)

| # | 결정 |
|---|---|
| D1 | 범위: 대조 + 이슈 등록 + 구현 플랜까지. 구현 착수는 별도 승인 |
| D2 | 갭 1·2·3 전부 + 선택 사항 4개 모두("레지스트리의 모든 기능을 구현하고 싶음") |
| D3 | 검색 노출 범위 = 기존 읽기 권한과 동일(권한 없는 패키지는 존재도 숨김) |
| D4 | fuzzy = PostgreSQL pg_trgm. 자유 검색어·`name:`·`description:`만. `scope:`·`author:`는 fuzzy 없는 대소문자 무시 부분 일치, `pkg:`는 purl 결정적 매칭(SE-0536 Fuzzy matching MUST) |
| D5 | 스키마 위반 metadata는 422로 거부, 추가 필드는 허용·저장 |
| D6 | Basic 인증 게시는 비밀번호 칸에 publish 토큰만 허용(계정 비밀번호 불가) |
| D7 | 202 비동기 게시는 `Prefer: respond-async`일 때만, 기존 RegistryWorker job으로 처리. 기본은 동기 201 |

## Feature

| F | 내용 | 완료 조건 |
|---|---|---|
| F1 (#556) | 게시 metadata 저장·반환: Appendix B 스키마 검증(422), release에 JSON 저장(마이그레이션), 4.2 `metadata`에 반환. 서명된 metadata와 저장본 일치 | Linux DB 테스트: 저장·반환, 스키마 위반 422, 추가 필드 보존, 무서명/서명 경로 |
| F2 (#557) | `GET /availability`: 200, `Content-Version: 1`, `{"capabilities":{"search":{}}}`(F3 머지 전에는 빈 객체) | 라우트 테스트, 인증 정책은 읽기와 동일 |
| F3 (#558) | `GET /search?q=`: AIP-160 부분집합 파서(자유어, `scope:`·`name:`·`description:`·`author:`·`pkg:`, AND/OR/NOT, OR가 AND보다 우선, 따옴표), pg_trgm fuzzy, 관련도 정렬 + identity 보조 정렬로 결정적 순서, `limit`(1~100, 기본 20)·`offset`(기본 0), 응답 `results`(항목마다 필수 `identity`)·`total`·`offset`·`limit`, identity당 1건·`total`은 고유 패키지 수(MUST), 빈 `q`는 빈 결과, 문법·파라미터 오류는 400 problem+json(원인 detail), 모르는 qualifier 400, `pkg:`는 purl(`swift/scope/name@version`), 읽기 권한 필터 후 집계(MUST). 입력 방어: SQL 파라미터 바인딩만, LIKE 특수문자 이스케이프, `q` 길이·토큰·연산자 수 상한(초과 400), statement timeout, 검색 전용 rate limit(429+Retry-After) | 파서 단위 테스트, DB 테스트(권한별 노출·집계 제외, 다중 버전 중복 제거, fuzzy 범위, 부분 일치, 정렬 일관성·페이지 경계, 악성 입력·상한 초과 400, 429). 시드 1만 패키지·10만 버전에서 EXPLAIN과 p95 지연 기록 |
| F4 (#559) | Basic 인증 게시: `Authorization: Basic base64(user:token)`의 토큰만 검증, 401에 `WWW-Authenticate: Basic, Bearer` | 인증 테스트(토큰 성공, 계정 비밀번호 거부, 감사 기록) |
| F5 (#560) | 202 비동기 게시(Registry §4.6.3.2): `Prefer: respond-async` → 202 + `Location`(상태 URL) + `Retry-After`. 상태 URL: 처리 중 202 + Retry-After, 성공 301 + Location(릴리스), 실패는 동기와 같은 4xx problem(MUST). `DELETE` 상태 URL로 취소(처리 전이면 취소·임시 업로드 회수, 완료 뒤면 409). worker job: 동시 처리 상한, 재시도 상한, 멱등(같은 scope·name·version), 임시 업로드·상태 보존기간, 큐 상한 초과 시 503+Retry-After, worker 재시작 시 진행 중 항목 재개 | DB 테스트(동기 기본 유지, 비동기 성공·실패 응답이 동기와 동일, 취소 전·후, 중복 409, 큐 상한, 재시작 재개) |
| F7 (#561) | 목록 Link `canonical`·`alternate`: 등록된 저장소 URL(metadata `repositoryURLs`·identifiers 매핑)로 부착 | 라우트 테스트 |

순서: F1(metadata 컬럼) → F2(availability, capabilities 빈 객체) → F3 착수 전 운영 DB에서 `CREATE EXTENSION pg_trgm` 권한 확인(없으면 사용자 대기) → pg_trgm·인덱스 마이그레이션(재실행 안전, metadata 없는 기존 릴리스 유지, revert 검증) → F3, 머지 시 `search` capability 켬 → F4 → F5 → F7(F1의 repositoryURLs 의존). F8(#562): 처음 쓰는 사람용 안내(`docs/`에 set → login → metadata 작성 → publish → search → `.package(id:)` → resolve)와 로컬 compose에서 그대로 실행한 기록.

## 공통 규칙

AGENTS.md 4·5·6절, 브랜치 feature/s16-* → develop → main, 코드 수정은 /codex:rescue, 빌드·테스트는 Linux swift:6.1 + 일회용 DB, OpenAPI(contracts) 갱신 후 `gen:api`, CHANGELOG, `graphify update .`.

## 검증 명령

저장소 루트 기준(AGENTS.md 4절).
- 서버(Linux swift:6.1 컨테이너, openssl·python3 설치, RUN_DB_INTEGRATION_TESTS=1, 일회용 postgres:16): `swift build --package-path server --build-tests` → `swift test --package-path server`, swiftformat 0.62.1 `--lint server`
- 계약: `contracts/openapi` 갱신 → `npx -y pnpm@9.15.4 --dir web run gen:api` → 생성물이 변경 계약과 일치
- 웹: `npx -y pnpm@9.15.4 --dir web install --frozen-lockfile --ignore-scripts` → `run lint` → `run test` → `run build` → `run e2e:install` → `run e2e`
- MCP·scripts: AGENTS.md 4절 명령 그대로
- 실제 소비자: SwiftPM CLI로 로컬 compose에 publish(metadata 포함)·resolve, `swift package-registry search`는 SE-0536 포함 툴체인이 있을 때만(없으면 사용자 대기)

## 범위 밖

클라이언트 기능, mTLS, 검색 정렬 옵션(SE-0536 Future Directions), cursor 페이지네이션, 웹 UI 검색 화면.
