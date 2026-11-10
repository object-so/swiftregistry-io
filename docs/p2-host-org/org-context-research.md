# 조직 선택과 데이터 경계 조사 — #584

착수 기준은 `dfba9a389ee3ce38c2dffb78275573c8f286e2a6`이다. 이 문서는 구현 전 확인한 구조와 검증할 조건을 구분한다.

## 확인한 현재 구조

| 위치 | 현재 동작 | 작업에 미치는 영향 |
|---|---|---|
| `web/components/AppShell.tsx:121` | slug 순 첫 멤버십을 미리보기로 표시 | 실제 선택 조직이 없고 링크에도 조직 문맥이 없음 |
| `web/app/[locale]/(app)/dashboard/page.tsx:34` | 모든 소속 조직의 패키지를 모음 | 선택 조직의 업무 화면과 전체 조직 목록의 목적을 구분해야 함 |
| `web/app/[locale]/(app)/tokens/page.tsx:35` | owner 조직만 정렬해 첫 항목 사용 | 셸의 첫 멤버십과 다른 조직을 고를 수 있음. 이는 정적 추론이며 격리 fixture로 재현할 대상 |
| `ObservationDashboard`, `PackagesManager`, `JFrogManager`, `CertificateDetail`, `SigningManager` | 각자 조직 상태·기본값·최근 선택을 결정 | URL·탭·화면·제출 대상의 일치와 지연 응답 폐기를 함께 검증해야 함 |
| `web/lib/auth/session.ts:67` | React `cache()`로 요청 내 세션 조회 중복 제거 | 브라우저 라우터 캐시나 권한 회수 검증을 대신하는 것으로 취급하지 않음 |

현재 사용자에게 허용되지 않은 조직 데이터가 노출된 보안 결함을 확인한 것은 아니다. 조직 선택의 분산과 문맥 불일치를 먼저 재현하고, 인가 경계는 별도 사용자·조직 fixture로 검증한다.

## 공식 문서에서 확인한 제약

Next.js의 공유 layout은 탐색마다 다시 실행되지 않고 최신 검색 매개변수를 직접 받지 않는다. 조직 해석은 Page의 입력과 데이터 접근 지점에서 처리하며, layout만의 로그인 검사를 매 요청 인가로 세지 않는다. [layout 문서](https://github.com/vercel/next.js/blob/v16.4.5/docs/01-app/03-api-reference/03-file-conventions/layout.mdx), [인증 가이드](https://github.com/vercel/next.js/blob/v16.4.5/docs/01-app/02-guides/authentication.mdx)

Next.js 클라이언트 캐시는 layout과 뒤로/앞으로 이동에서 재사용된다. `router.refresh()`도 영향을 받지 않는 클라이언트 상태를 유지하므로, 조직이 바뀌었을 때 폼·토큰·응답 상태가 자동 초기화된다고 가정하지 않는다. [클라이언트 캐시](https://github.com/vercel/next.js/blob/v16.4.5/docs/01-app/04-glossary.mdx), [useRouter](https://github.com/vercel/next.js/blob/v16.4.5/docs/01-app/03-api-reference/04-functions/use-router.mdx)

React 서버 `cache()`는 서버 요청마다 초기화된다. HTTP `private`는 공유 캐시 저장을 제한하며, `no-store`와는 의미가 다르다. 서버 요청 메모화·Next 데이터 캐시·클라이언트 캐시·HTTP/공유 캐시를 각각 검사한다. [React cache](https://react.dev/reference/react/cache), [RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html)

Sosumi의 `URLSessionTask.cancel()`과 Xcode Documentation의 `urlCache`도 확인했다. 취소 요청 후에도 확인 전 콜백이 올 수 있다는 Foundation 규약은 응답 폐기 검증의 보조 참고다. 이를 웹 `fetch`나 서버 트랜잭션 취소의 실행 증거로 사용하지 않는다. [Apple cancel](https://developer.apple.com/documentation/foundation/urlsessiontask/cancel()), [Apple urlCache](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/urlcache)

설치된 Next.js는 16.4.2이며 Context7의 인접 문서 인덱스는 16.4.5였다. 의존성을 올리지 않고 현재 설치 버전에서 사용할 API와 동작을 검증한다.

## 구현 전 고정할 검증 조건

- URL의 명시적 조직 UUID를 기준으로 현재 멤버십·역할을 확인한다. slug, 누락·중복·잘못된 값, 삭제·초대 전 상태를 구분해 정규화한다.
- 조직 0/1/다수와 권한 없음·세션 만료의 문구·행동·도착·뒤로가기 fixture를 만든다. 최근 선택은 힌트이고 다른 탭을 자동 변경하지 않는다.
- 조직별 요청·응답·캐시·폼을 분리한다. 전환 시 기존 폼 폐기 확인, 제출 대상 재검증, 취소 확인 전 응답과 늦은 완료의 폐기를 확인한다.
- 권한 회수·조직 삭제·사용자/세션 변경·직접 링크·새로고침·탭·뒤로가기를 검사한다. private 응답과 오류의 캐시 헤더도 확인한다.
- 현재 서버의 인가는 유지하고 매 API 요청에서 멤버십과 동작 권한을 재확인한다. Team/grant 확장과 독립 과금 정책은 #586/#585의 범위로 유지한다.

Claude Design은 Playwright로 직접 제어한다. Opus 5.5 Low를 전송 전에 확인하고, 재연결로 Medium으로 돌아갔을 때는 Low 선택 후 `Change effort` 확인을 눌렀다. Object DS를 유지하며 조직 전환·거부·미저장 확인 시안을 보완했다. 원본 ZIP과 실행 결과는 #584의 단계별 근거로 관리한다.

## 실측으로 정정한 역할 경계

현행 `MembershipRole`은 `owner`, `admin`, `member`다. `admin` 자체를 미구현 역할로 분류하면 안 된다. 다만 역할 이름만 보고 소유자 권한을 부여하지 않는다. 현재 토큰·결제·멤버·감사·조직 설정·SSO·보안·웹훅 화면은 각각 확인한 owner 전용 규칙을 유지한다. 일반 멤버 조회를 허용하는 화면은 별도로 구분한다. Developer·Read-only·Billing 등 세분화와 Team/grant는 #586에서 판단한다. [역할 enum](../../server/Sources/RegistryCore/Entities/Enums.swift), [관측 API 인가](../../server/Sources/RegistryAPI/Observation/ObservationStore.swift)

## 브라우저 복원과 검증 경계

HTTP 캐시와 페이지 전체 메모리 복원은 다르다. Chrome은 안전 조건에 따라 `Cache-Control: no-store`인 페이지도 BFCache에 둘 수 있다. 따라서 응답 헤더만으로 뒤로가기에서 예전 멤버십과 화면이 되살아나지 않는다고 가정하지 않는다. [Chrome의 no-store/BFCache 정책](https://developer.chrome.com/docs/web-platform/bfcache-ccns)

복원 여부는 `pageshow`의 `persisted`로 확인할 수 있다. `pagehide`/`pageshow`를 이용한 복원 시 신원·조직 재검증과, 보존된 민감 화면이 다시 표시되는 시점을 브라우저 fixture로 검사한다. `beforeunload`에만 서버 작업 취소나 권한 회수를 맡기지 않는다. 확인 화면과 복원 시 새 문서 로드, 포커스 복귀 시 신원·선택 조직 역할 재확인을 구현했다. 같은 사용자·권한이면 폼을 유지하고, 만료 시 새 탭 로그인과 재확인, 계정·권한 변경 시 명시적 새로고침을 제공한다. 관련 단위 테스트 7건은 통과했지만 실제 브라우저의 표시 시점·모달 복귀·BFCache 동작은 아직 수용 전이다. [HTML 표준](https://html.spec.whatwg.org/multipage/nav-history-apis.html#the-pagetransitionevent-interface), [WebKit 이벤트 배경](https://webkit.org/blog/516/webkit-page-cache-ii-the-unload-event/)

관리 API 클라이언트의 기본 요청 캐시는 `no-store`다. 서버는 공개 장애 API를 제외한 관리 응답에 `private, no-store`와 Cookie/Authorization Vary를 적용한다. CORS 뒤 가장 바깥 캐시 경계를 등록하고, 오류 렌더러 안쪽에 요청 제한을 설치해 선처리 응답과 RFC 9457 오류 형식을 모두 보존한다. 요청 제한 형식 회귀 테스트 1건도 Linux 빌드 후 통과했다. 이 전송 정책의 XCTVapor 6건과 관련 기존 경로 128건을 검증했다. 실제 조직 인가·브라우저·BFCache 검증을 대신하지 않는다. SwiftPM 레지스트리 읽기의 `Authorization` 캐시 정책은 분리해 보존한다.

## 변경 영향과 남은 수용

| 영역 | 변경 | 검증 경계 |
| --- | --- | --- |
| API 전송 | 관리 성공·오류·앞단 응답의 캐시 헤더를 통일한다. 메서드·경로·본문은 유지한다. | fixture HTTP 6건, 관련 경로 128건 통과. 실제 DB 전체·브라우저 검증은 진행 중이다. |
| DB·도메인 | 테이블·마이그레이션·역할을 추가하지 않는다. 현행 멤버십과 owner 전용 검사를 사용한다. | 최신 멤버십·권한 회수·동시 요청의 실제 여정 검증이 필요하다. |
| DTO·OpenAPI | 본문 스키마는 유지하고 관리 응답의 캐시 헤더 상수 25개를 갱신한다. | 실제 `pnpm gen:api` 산출물 차이를 검토했다. 레지스트리 읽기 타입은 바이트 단위로 동일하다. |
| 웹 호출자 | 페이지와 공통 셸은 URL의 조직 ID를 전달한다. 조직이 선택되지 않은 개요는 다른 조직 데이터를 합치지 않는다. | API 예외·서명 릴리스 경로·세션 변경·모든 폼의 완료/폐기를 포함한 최종 여정 검증은 남아 있다. |
| CLI·MCP | API 본문 계약은 유지한다. 관리 API 캐시 응답 헤더만 달라진다. | 실제 CLI/MCP 제품 정합은 P4에서 대조한다. 이 변경으로 완료 처리하지 않는다. |
| 시안·언어 | 현행 디자인 시스템을 유지하고 조직 선택·실제 미러 결과가 아닌 예시임을 3언어로 표시한다. | 새 선택 전 상태와 최종 ZIP·오프라인·반응형/테마 대조는 최종 수용 대상이다. |

형식 검증은 저장소에 고정된 SwiftFormat 0.62.1과 기존 설정을 사용한다. 443개 파일 중 수정 필요 0건이며 기존 제외 2개를 유지했다. 종료 결과와 소스 해시는 실행 원장 및 #584의 단계별 근거가 정본이다.

첫 서버 전체 실행은 테스트 PostgreSQL의 WAL 임시 공간 부족과 TLS fixture의 Python 부재로 실패했다. 별도 포트의 새 테스트 DB와 공개 SDK의 Python, 3언어 문서 fixture를 준비한 후 같은 테스트 기준으로 재검증했다. Linux Swift 6.1 전체 실행은 종료 코드 0, XCTest 929건(17건 skip, 실패 0), Swift Testing 555건 성공이다. 선택 통합 17건은 저장소/MinIO·TLS 10건, 메일 2건, 브라우저 2건, Redis·검색 성능·실제 SwiftPM 각 1건이며 이 실행으로 검증했다고 주장하지 않는다. 일반 DB 통합은 활성화했다. 최종 CI와 실제 브라우저 검증은 별도 수용 대상이다.

## 서명·릴리스 문맥 추가 검증

서명 화면은 페이지가 검증한 조직을 사용하며 이전 `signing.org` 저장값 복원과 `history.replaceState`를 제거했다. 인증서·신뢰 루트 등록, 정책 편집, 릴리스 좌표 조회의 입력과 진행 요청을 조직 전환 보호에 연결했다. 정책 조회·정책 편집·버전 입력은 각각 미저장 상태를 추적해 한 폼의 저장으로 다른 폼의 보호를 해제하지 않는다.

릴리스 서명 상세는 현재 멤버십과 경로·쿼리의 조직을 대조한다. 과거 링크는 릴리스 좌표를 보존해 조직 쿼리가 있는 정규 URL로 이동한다. 패키지·인증서 링크와 정책 조회 폼도 같은 조직을 전달한다. 해당 6건은 수정 전 2건 성공/4건 실패, 수정 후 6건 성공이다. 관련 9개 파일 63건과 실제 `pnpm lint`(입력 312개 파일)를 검증했다. 이는 아직 실제 브라우저·전체 서버·CI·배포 수용 근거가 아니다.

## 나머지 폼과 온보딩

인증서 철회 확인, 조직 생성, CI 스니펫 생성의 입력·진행 상태도 전환 보호에 연결했다. 관련 재현 3건은 수정 전 실패, 수정 후 성공이다. 공통 셸 밖에서 쓰는 폼은 활성 상태에만 beforeunload 경고를 등록하고 완료·해제·unmount 때 제거한다(재현 1건 실패 후 성공). 온보딩 완료 링크는 선택 조직 ID를 유지한다. 인증/복구/SSO 로그인 폼은 조직 선택 UI 밖의 인증 거래로 구분하며 #583의 거래·복귀 URL 경계와 함께 검증한다.

새 조직 생성 성공 링크는 생성 응답의 조직 ID를 포함하는 일반 문서 링크를 사용해 새 멤버십과 셸을 다시 읽는다. 생성 요청 중 입력을 비활성화해 진행 요청의 응답으로 이후 입력이 사라지는 상황을 막았다. 최신 관련 7개 파일 61건과 pnpm lint(314개 입력 파일)가 성공했다.

## 포커스 실증의 도구 설정과 추가 경쟁 상태

Playwright 1.64.1은 주 프레임 초기화 때 `Emulation.setFocusEmulationEnabled`를 true로 설정한다. 기본 실행에서는 탭을 바꿔도 각 문서가 focused=true이고 focus/blur 이벤트가 없었다. 같은 고정 Chromium의 작은 별도 probe에서 이 설정을 해제하자 신뢰된 focus/blur 이벤트를 관측했다. 실제 활성화 검증에만 이 설정을 해제하며 합성 focus 이벤트나 시간 제한 완화로 결과를 만들지 않는다. [고정 버전 소스](https://github.com/microsoft/playwright/blob/v1.64.1/packages/playwright-core/src/server/chromium/crPage.ts#L552), [공식 프로토콜](https://chromedevtools.github.io/devtools-protocol/tot/Emulation/#method-setFocusEmulationEnabled)

별도로 화면 숨김과 창 blur 직후의 빠른 복귀에서 이전 요청이 새 검사를 막는 경로를 각각 재현했다. 취소 요청을 새 요청으로 대체하고 해당 요청만 결과/오류/타이머를 정리하도록 했다. blur는 진행 요청만 취소하며 배경 창 자체를 새로 가리지 않는다. 관련 10건과 실제 API용/독립 E2E용 두 환경의 pnpm lint·build가 통과했다. 기존 890건 전체 단위 결과는 수정 전 소스로 보존하고 최신 전체 결과로 주장하지 않는다.

## 실제 API 브라우저 수용 근거와 남은 경계

시도 8의 20개 안정 case ID가 모두 완료됐고 before/after API 검증도 각각 1건 종료 0이었다. 구/신 RP, 쿠키 경계, 조직 단일/생성/전환, dirty 취소·폐기, 탭 독립성, 없는 조직 직접 URL, private 성공·오류 캐시, 새 탭 로그인과 입력 보존, 조직 삭제 후 API·재로드 거부, 최종 조직 없음 상태를 확인했다. 1280×900과 390×844 light 캡처는 에이전트가 직접 열어 선택 표시·메뉴 간격·긴 옵션 줄바꿈을 확인했다. 전체 픽셀/ZIP 정렬·모든 언어/테마 검증이나 사람의 승인으로 간주하지 않는다. [GitHub 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6761707120)

기존 저장소 E2E는 462개를 수집했으며 첫 분할의 115건 성공 뒤 복합 수용 흐름 1건의 구형 제목/fixture 불일치를 확인했다. Mock의 초기 me/조직 목록과 생성 후 상태를 맞추고 HTTP 계약 2건을 실제 실행했다. 이전 fixture에서 본문 어서션 2건 실패, 수정 후 성공이며 초기 CSRF 준비 오류는 유효 재현으로 쓰지 않는다. 이 mock은 합성 세션의 제한된 생성 시나리오이고 다중 조직·재인증의 실제 지속성은 Native API 실증으로 구분한다.

당시 남아 있던 역할 변경과 SSR 인증 만료의 추가 결과는 아래에 기록한다. 현재 남은 수용에는 최신 전체 단위/기존 E2E·CI, 실제 뒤로가기/BFCache, 60개 경로의 적용/제외 표와 3언어·두 테마/시안 대응, 실행 자원 회수와 배포가 있다.

현재 착수 기준과 고정 입력의 page.tsx는 60개 패턴이다. 기존 59개 기준 이후 #223에서 추가한 `/(public)/sponsor` 준비 안내 페이지가 포함된다. 60개 모두의 파일 해시·임시 적용 분류를 실행 원장의 `584-page-scope-inventory.json`에 남겼다. 분류 자체는 상태·언어·테마 실행 증거가 아니며 공유 컴포넌트 영향과 함께 최종 대조한다.

## 권한 강등·복구의 실제 API 브라우저 검증

시도 12는 진단 행 2개를 제외한 안정 case ID 24개, before/after API 각 1건과 모든 관찰 프로세스 종료 0을 확인했다. 공동 소유자는 다른 조직의 토큰에 접근할 수 없다. owner→member 변경 후 기존 토큰 폼의 조회·제출은 404이며, 재로드도 선택 조직을 보존한 채 404가 된다. admin은 기존 owner 전용 토큰 기능에 접근할 수 없고, owner 복구 후에는 정상 접근한다. 다른 조직의 역할은 유지된다. 앞선 시도의 로그인 이동·비활성 탭 입력·미확인 포커스 실패는 보존했으며 제품 권한 검사의 실패나 성공으로 확대하지 않는다. foreground와 신뢰된 native focus 전환을 확인하도록 검증 절차를 보완했고 기대값·timeout을 완화하지 않았다. [24개 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6763303991)

최신 desktop/mobile light 캡처도 직접 열어 조직 표시·메뉴 구분·입력 여백·긴 옵션 줄바꿈을 확인했다. 실제 운영 DNS/TLS, 하드웨어 패스키, 외부 IdP, 전체 언어/테마/시안 정렬과 배포의 증거는 아니다.

## SSR 목록 조회 사이의 인증 만료

페이지의 Me 조회가 성공한 뒤 목록 조회에서 401을 받는 경우를 재현했다. 조직·패키지·scope·멤버·토큰·감사 6개 접근자에 현재 locale을 명시하고 23개 페이지 호출부를 갱신했다. 인증 없음/401은 해당 언어 로그인으로 이동하고, 200 빈 목록과 5xx 오류는 서로 구분한다. 공용 `authenticatedGet`과 로그인 페이지의 세션 조회는 변경하지 않는다.

ko/en/ja × 6개 접근자에서 기존 구현의 인증 만료 재현 18건 실패와 정상 빈 목록/500 처리 36건 성공을 먼저 확인했다. 수정 후 54건 성공, Me 성공 이후 쿠키 소실까지 추가한 72건도 모두 성공했다. 이는 실제 서버 접근자에 Next 요청 상태·fetch·redirect를 대체한 단위 근거이며 브라우저/운영 증거로 확대하지 않는다. [SSR 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6763383225)

## 전체 E2E와 개정 시안 후보

최신 SSR 만료 수정이 포함된 입력에서 저장소 E2E 462개를 수집하고 116/116/141/89개로 순차 실행했다. 모든 안정 ID가 한 번씩 통과했고 실패·skip·flaky는 0이다. 각 묶음의 소스 해시는 수집 목록과 성공한 격리 E2E lint/build에 일치했다. 이후 수정한 파일은 토큰 페이지 단위 테스트의 명시적 locale 기대값 한 곳뿐이며 제품·E2E fixture/config 불변을 별도 해시로 확인했다. 이 수정 뒤 실행한 E2E라고 과장하지 않는다. 최신 단위/lint/build와 canonical CI는 별도로 대조한다. [전체 E2E 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6763793305)

Claude Design의 상태 정합 개정은 Opus 5.5 Low 확인과 Change effort 확인 후 진행했다. 같은 URL의 명시적 재로드, `/{locale}/login`, native fullscreen dialog와 시안 전용 모의 전환 설명을 정정했다. 직접 확인한 실패 상태는 불투명 전체 화면·native modal·Escape 차단·배경 초점 차단·재시도 후 원래 제어로의 초점 복귀가 동작했다. iframe 밖으로 Tab이 이동한 관측도 보존하며 완전한 포커스 순환 통과로 주장하지 않는다.

새 원본 ZIP 후보 SHA-256은 `7e61214018c17b7c94d69af947d23c97b46b43a96b2e5cb4331e0e192524157d`다. 28개 파일을 보존했고 종전 역할 정정 후보에서 메인 HTML과 썸네일만 달라졌다. 원본을 고치지 않고 외부 runtime 3개를 기존 검증 해시의 로컬 사본으로 연결한 오프라인 동반 디렉터리를 분리했다. 무네트워크 Linux 격리 환경의 새 브라우저 컨텍스트에서 공개·운영자 기본 진입 화면 × 1280/390 폭 4건이 성공했다. 외부 요청 0, JS 오류·실패 응답·깨진 이미지 0, 로컬 Pretendard 로드를 확인했다. 390 폭 두 캡처도 직접 열어 기본 배치를 확인했다.

이 결과는 원본 ZIP 자체의 완전한 오프라인 독립성이나 전체 상태/언어/테마 수용이 아니다. 현재 시안의 세션 콘텐츠 카드와 제품의 평면 콘텐츠 배치 등 시각 정합, changed/expired/선택 전/긴 옵션 상태와 전체 매트릭스, canonical CI·리소스 회수·배포는 계속 검증한다. 후보를 최종 수용 ZIP으로 표시하지 않는다.

## BFCache 검증 도구의 한계

Playwright는 기본 Chromium 인자로 `--disable-back-forward-cache`를 넣는다. 공식 탐색 문서도 BFCache 복원에서는 일반 navigation lifecycle이 생략되어 `page.goBack()`/`goForward()`의 내부 상태가 어긋날 수 있으며, 해당 복원 테스트를 지원하지 않는다고 명시한다. 따라서 저장소 E2E의 뒤로가기 성공을 BFCache 복원 성공으로 해석하지 않는다. 실제 복원 확인에는 별도 고정 브라우저 설정과 CDP history/Runtime 관찰, 진짜 `pageshow.persisted`의 관측, 복원 직전 덮개와 재검증 결과가 필요하다. 아직 해당 실행을 통과했다고 주장하지 않는다. [Playwright 기본 인자](https://github.com/microsoft/playwright/blob/main/packages/playwright-core/src/server/chromium/chromiumSwitches.ts), [공식 탐색 문서](https://github.com/microsoft/playwright/blob/main/docs/src/navigations.md#backforward-cache-bfcache)

## 정렬 후보의 세션 상태 매트릭스

정렬 ZIP SHA-256 `18fc83445c168c8a6f2e477ee476d30708789f13669d8c039c21abe82c7c25f4`로 새 오프라인 동반 사본을 만들었다. 시안에만 남았던 콘텐츠 카드와 의역 문구를 제거했고, 편집 중 괄호 오류를 수정한 뒤 새 캔버스 로드에서 runtime 오류가 없음을 확인했다. native dialog의 바깥 padding 24px, 내부 최대 폭 512px·간격 20px·테두리/별도 배경 없음, 제목 20px, 전체 폭 버튼과 정확한 제품 문구를 실측했다.

ko/en/ja × dark/light × 390/768/1280 × checking/failed/expired/changed의 72개 조합을 새 컨텍스트와 실제 시안 UI 선택으로 실행했다. 모두 성공했고 외부 요청·JS 오류·실패 응답은 없었다. 문구·크기·가로 넘침·버튼 폭/높이·Escape 및 배경 초점 차단·복귀 후 조직/화면 유지를 검사했다. checking 18개는 자동 복귀 전 측정했으며 나머지 54개는 캡처를 보존했다. 54개 캡처의 전체 화면 배경 픽셀은 dark `(9,11,16)`, light `(246,247,249)`로 각각 일관됐다. 일본어 dark 390 만료와 영어 light 390 변경 상태를 직접 열어 줄바꿈·여백·초점 표시를 확인했다. 전체 이미지의 사람 검토나 실제 제품/API/운영 인증 검증을 의미하지 않는다. [시안 매트릭스 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6764123181)

최신 웹 단위는 99개 파일 966건 모두 성공이다. 네 분할 원본, 현재 317개 웹 입력, 실제 API 호스트용 및 mock E2E용 두 격리 환경의 lint/build 해시가 일치한다. 실제 API용 Next fixture도 재기동했다. 리소스는 후속 실증을 위해 보존 중이며 아직 회수 완료는 아니다.
