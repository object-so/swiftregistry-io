# Read API 구현 노트 (SE-0292 대비)

Phase 2 read 경로(목록·메타데이터·매니페스트·아카이브·식별자)에서 SE-0292 SwiftPM Package Registry
명세 대비 **우리 구현의 결정과 차이**를 기록한다. 정본 와이어 스펙은
[`contracts/openapi/registry-read-v1.yaml`](../openapi/registry-read-v1.yaml), 구현은
`server/Sources/RegistryAPI/Read/`.

## 표현 협상 (Accept / 경로 확장자)

- 그룹 미들웨어(`ContentNegotiationMiddleware`)는 **API 버전만** 검증한다: 미지원 버전(예: v2) → **415**,
  형식 오류(예: `vx`) → **400**. Accept 부재/`*/*` → 기본 v1.
- Accept 해석은 **RFC 7231 §5.3.2 미디어 레인지 구체성 우선순위**로 표현별 수용을 확정한다
  (구체 타입/vnd = 3 > 타입 와일드카드 = 2 > `*/*` = 1). `application/vnd.swift.registry.v1` 같은 bare
  타입은 **JSON 기본**(모든 표현 허용이 아님).
- **경로 확장자(`.json`/`.swift`/`.zip`)가 표현을 선택**하면 Accept 기반 406을 적용하지 않는다(경로가
  Accept를 이긴다). 확장자가 없는 경로(메타데이터 등)만 비호환/q=0 Accept로 406.
- 각 핸들러는 자신의 표현을 `req.registryAccept.accepts(_)`로 확인하며 미수용 시 **415**(SE-0292 §3.5).
- 모든 레지스트리 응답에 `Content-Version: 1`(성공·오류)과 `Vary: Accept`(공유 캐시 오염 방지)를 단다.

## 오류 모델

- 모든 오류는 RFC 9457 `application/problem+json`(`ProblemErrorMiddleware`)으로 렌더하고
  `Content-Version`/`Vary`/`Allow` 등 abort 헤더를 보존한다. 내부 오류는 정보 누출 없는 일반 500.
- 매핑: 잘못된 scope/name/version → **400**, 패키지/버전/아티팩트 부재 → **404**, yanked → **410**,
  미지원 API 버전 → 415, q=0/비호환 표현 → 406, url 누락 → 400.

## 인증 / private read (#50)

- read 경로는 **기본 공개·인증 선택**이다. `ReadIdentityMiddleware`(비-거부)가 `Authorization`을 해석한다 —
  SE-0378의 **Bearer**(`Bearer <token>`)와 **Basic**(토큰 기반이라 password를 토큰으로, username 무시)을 모두
  받는다. 토큰이 소유 org의 `package:read`를 부여하면 그 org의 private를 읽을 수 있다.
- **비-거부**: 토큰 부재/무효/만료/폐기는 401이 아니라 익명으로 강등한다(public은 정상 200). private 패키지는
  미인가 시 **부재와 동일한 404**(anti-enumeration) — `findPackage`/`findIdentifiers` chokepoint에서
  `ReadAuthorization` predicate로 가린다.
- 세션 쿠키 경로는 두지 않는다 — 배포 분리(`app.`/`registry.` 호스트)에서 host-only `swr_session`은 레지스트리
  호스트로 전송되지 않아 무력하다. SwiftPM 클라이언트는 `Authorization` 토큰을 쓴다(웹 대시보드 private read는 후속).
- **캐시(`ReadCachePolicyMiddleware` + `ProblemErrorMiddleware`)**: read 인가는 `Authorization`에 종속되므로
  **모든** read 응답(성공/에러)에 `Vary: Authorization`을 단다(자격증명별 캐시 키링 — 익명 private 404가 토큰
  요청에 재생되는 누출 방지). 자격증명을 제시한 응답은 `Cache-Control: private, no-store`로 덮어쓴다. 정책은
  `req.readCachePolicy`로 적재해 에러 경로(throw → 전역 problem 렌더)에서도 동일 적용한다.
- 아래 §들의 `Cache-Control: public, max-age=60`은 **익명** 응답 기준이다(자격증명 제시 시 위 규칙으로 no-store).

## §4.1 목록

- `releases`는 **버전 문자열을 키**로 하는 객체이며 값은 `{url, problem?}`. **yanked 릴리스도 목록에
  유지**하되 슬림 inline `problem`(`{status:410, title:"Gone", detail}` — 전역 problem의 `type`/`instance`
  제외)을 단다.
- 와이어 순서는 **precedence 내림차순**을 보존한다(Foundation JSONEncoder가 동적 키 순서를 보존하지
  않으므로 버전 키 레벨을 수동 직렬화).
- `Link: rel="latest-version"`은 **non-yanked 최고 precedence**(prerelease 포함, §4.1). 전부 yanked면 생략.
- `Cache-Control: public, max-age=60`(목록은 publish/yank로 변함 — immutable 금지).

## §4.2 메타데이터

- 본문 `{id, version, resources, metadata, publishedAt?}`. Phase 2는 `resources`/`metadata`가 비어도 키를
  유지(`[]`·`{}`). `publishedAt`은 ISO 8601(있을 때).
- **Digest 헤더는 메타데이터 응답에 달지 않는다** — Digest는 표현(본문) 다이제스트라 JSON 본문과
  대조돼 실패한다. 아카이브 체크섬은 본문 `resources[].checksum`(hex)으로 전달하고, 아카이브 Digest
  헤더는 §4.4 다운로드 응답에 단다.
- `Link`: latest/successor/predecessor(**non-yanked 형제**로만 — yanked로 유도 금지).
- yanked → **410**. `.json` 확장자는 try-raw-then-fallback으로 해석(`1.0.0-alpha.json` 같은 실제 버전 보존).
- `Cache-Control: public, max-age=60`(yank로 410이 될 수 있어 immutable 금지).

## §4.3 매니페스트

- `?swift-version=X` → **정확히** `Package@swift-X.swift` 파일명 매칭 시 200(text/x-swift), 없으면 무버전
  `Package.swift`로 **303**(best-match 아님). 파일명 토큰("4")과 선언 tools-version("4.0")은 다를 수
  있으며 매칭은 **파일명** 기준.
- 매니페스트는 PR2의 `ManifestDocument` **인라인 TEXT**라 객체 스토리지 없이 서빙한다. 발행 시
  파일명 형식·tools-version↔파일명↔본문 일치를 강제(throwing init + ModelMiddleware + DB CHECK).
- `Link rel="alternate"`(filename·swift-tools-version 속성). yanked → 410. `Cache-Control: max-age=60`.

## §4.4 소스 아카이브

- **운영 private**: 인증·yank·Range 사전 검사와 객체 길이 확인 뒤 **303**으로 최대 60초 유효한
  HTTPS S3 서명 URL을 반환한다. API는 아카이브 바이트를 스트리밍하지 않는다(`SECURITY.md` 불변식).
  redirect와 최종 객체 응답 모두 `private, no-store`다. 클라이언트는 릴리스 metadata의 checksum과
  signing material로 다운로드를 검증한다. 발급된 capability는 토큰 폐기/yank 뒤에도 남은 TTL 동안
  유효할 수 있으므로 새 발급의 차단과 이미 받은 URL의 만료를 구분한다.
- **public 및 개발/테스트 private**: Vapor `managedAsyncStream`으로 버퍼링 없이 프록시
  스트리밍하며 클라이언트 중단이 업스트림으로 전파된다. 아래 200/206 응답 헤더와 Range 규칙은
  이 스트리밍 경로에 해당한다. 운영 private의 최종 Range 응답은 S3가 처리한다.
- `.zip` 경로 suffix 자체가 표현 선택자라 **Accept 게이트(415) 없음**. `Digest: sha-256=<base64>`(저장
  hex 변환, `resources[].checksum`과 동일 바이트, 200만), `Accept-Ranges: bytes`, `ETag`(checksum),
  `Content-Disposition`.
- **Range**(RFC 7233 단일 구간): closed/open-ended/suffix → 206 + `Content-Range`, 다중·malformed → 200
  무시, 불만족 → **416**(+`Content-Range: bytes */{total}`, 본문 없음, problem+json 아님). overflow 안전.
- yanked → 410. 스토어 길이와 기대치 불일치 시 under-run 대신 500. `Cache-Control: max-age=60`.
- `SourceArchiveDescriptor`는 Encodable이 아니며 API JSON에 스토리지 키를 넣지 않는다. 운영
  private 서명 URL에는 인가된 클라이언트가 사용할 객체 경로가 포함된다.
- S3/MinIO 통합 검증은 명시 opt-in으로 실행한다. 단기 URL 검증에는 HTTPS fixture/CA가 필요하며,
  내부 저장소 endpoint와 외부 다운로드 endpoint를 분리하는 프록시 topology도 검증한다.

## §4.5 식별자

- `GET /identifiers?url=<repo>` → `{identifiers: ["scope.name", ...]}`. `RepositoryURL` canonical로 정규화해
  exact 매칭(2차 정규화기 없음 — `https://github.com/x/y`와 `…/y.git`·대문자 호스트 동일 매칭).
- `url` 누락/빈 값 → **400**, 파싱 불가 → 400, 매칭 없음 → **404**. `Cache-Control: max-age=60`.

## base URL / 보안

- 절대 URL(`releases[v].url`, Link)은 라우트가 소유하는 base에서 구성한다. `REGISTRY_BASE_URL`은 startup에
  **절대 http(s) origin**으로 검증(userinfo/경로/query/fragment 거부, 포트 범위, 운영은 https 강제).
  미설정 시 운영은 **fail-closed**(스푸핑 가능한 Host로 절대 URL 미구성), 개발/테스트는 검증된 Host로 파생.

## 패키지 서명(SE-0391)

- `PUT /{scope}/{name}/{version}`은 `X-Swift-Package-Signature-Format: cms-1.0.0`과
  `source-archive-signature`를 함께 받는다. 발행할 수 있는 버전 문자열은 256바이트까지다(다운로드 응답의 파일 이름에 들어간다). 각 서명 파트의 디코딩된 상한은 8 KiB다. 다운로드 응답이 서명을 base64로 헤더 하나에 싣는데, 가장 좁은 한도인 HTTP/2 헤더 목록 크기(SwiftNIO 기본 16 KiB) 안에 들어야 하기 때문이다. 두 서명의 서명자가 다르면 거부한다. 파트의 `Content-Transfer-Encoding`은 binary·7bit·8bit·base64·quoted-printable을 받는다.
- 서명은 단일 ECDSA P-256 CMS 분리 서명이다. 조직의 신뢰 루트·키 상태와 코드 서명 체인을 검증한다.
  잘못된 형식·짝 누락·서명 불일치·신뢰 실패·폐기·차단·만료·용도 위반은 422, 크기 초과는 413이다.
  헤더와 서명 파트가 모두 없는 미서명 발행은 기존대로 허용한다.
- `metadata-signature`에는 `metadata` 파트가 필요하며 그 데이터(CTE 디코딩 후)를 같은 방식으로 검증한다.
  서명은 릴리스와 같은 트랜잭션에서 불변 레코드로 저장한다.
- `GET /{scope}/{name}/{version}`의 서명된 `source-archive` 리소스에만
  `signing: {signatureBase64Encoded, signatureFormat}`을 추가한다. 미서명 리소스는 키를 생략한다.
- 아카이브 다운로드 200/206은 `X-Swift-Package-Signature-Format`과
  `X-Swift-Package-Signature`(base64)를 제공한다. 206의 서명도 전체 아카이브 대상이다.
  기존 ETag·캐시·Range·Digest 동작은 유지한다.
- 관리 API의 릴리스 서명 조회는 서명 형식과 검증 당시 서명자 인증서 지문·공개키 지문·subject를 반환한다.
  `registryAttestation.present`는 계속 false다. 허용 서명자 정책은 별도 작업이다.


### 패키지별 허용 서명자 정책 (#88)

세션 인증 관리 경로 `/api/orgs/{id}/packages/{scope}/{name}/signing-policy`는 GET(멤버), PUT·DELETE(owner)를 제공한다.
GET은 정책이 없으면 `200 {"policy":null}`이며, 없는 패키지·다른 조직·권한 없음은 404다. PUT은 전체 교체(upsert),
DELETE는 204다. 권한과 패키지 존재를 본문 해석보다 먼저 확인한다. PUT 본문은 16 KiB, 허용 서명자는 100개까지다.
`requireSignature`, `enforcement`(`warn`·`reject`), `allowedSigners`(서명 인증서 응답의 `publicKeyFingerprint` — 키 비트열의
SHA-256 이며 SubjectPublicKeyInfo 전체의 해시가 아니다)를 받는다.
지문은 정규화하며 알 수 없는 enforcement·잘못된 지문·개수 상한 초과는 422다. 응답은 `private, no-store`다.
정책 변경 감사는 `signing.policy.updated`·`signing.policy.deleted`이며, 패키지 좌표와 필수 여부·강제 모드·서명자 수만
기록한다(지문 목록은 기록하지 않음). 릴리스 서명 상태 응답은 바꾸지 않는다.

정책이 없으면 allow다. 서명 필수인데 미서명이면 `unsigned`, 검증된 서명자의 공개키 지문이 비어 있지 않은 허용 목록에
없으면 `signerNotAllowed` 위반이다. 빈 목록은 서명자를 제한하지 않는다. 서명 체인·용도·폐기·차단은 선행 검증기가
거부한다. `reject` 위반은 publish 403이고 detail은 사유만 설명한다. `warn`은 201과 기존 SE-0391 응답 그대로이며,
`publish.signing_policy.warned` 감사에 사유와 서명자의 인증서 지문(서명된 경우)을 남긴다.

서명 검증 직후 아티팩트 put 전에 인가·중복·정책을 사전 점검한다. 최종 평가는 `FluentPublishStore.persist`의 저장
트랜잭션 안에서 한다. 서명이 있거나 패키지가 이미 있으면 조직 owner 행을 `ORDER BY user_id FOR SHARE`로 잡고,
정책은 **잠금 뒤에** 조회하며 서명 키 상태·신뢰 루트도 같은 잠금 아래 재확인한다. 정책 행이 보이지 않는다는 것은
잠금을 생략할 근거가 아니다 — 첫 정책을 만드는 쓰기가 커밋 전이면 보이지 않는다. 잠금을 생략하는 것은 이
트랜잭션이 새로 만든 패키지의 미서명 발행뿐이다(커밋 전에는 owner 에게 보이지 않아 정책이 붙을 수 없다).
최종 reject는 트랜잭션을 되돌려 릴리스·서명·아티팩트 DB 행을 남기지 않는다. 거부 감사
`publish.signing_policy.rejected`는 기존 실패 감사 미들웨어가 트랜잭션 밖에서 남기므로 되돌림에도 남는다.
put 뒤 드물게 발생하는 거부의 콘텐츠 주소 객체는 중복 버전 경쟁과 같이 즉시 삭제하지 않고 보존한다. 다른 성공
발행과 같은 키를 공유할 수 있으므로 콘텐츠 주소 기반 GC(#163)의 대상으로 남긴다. 이 변경은 객체 삭제나 GC를
새로 구현하지 않는다.
