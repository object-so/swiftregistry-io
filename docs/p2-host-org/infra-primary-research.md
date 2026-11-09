# P2 호스트 인프라: 공식 문서 조사

조사일: 2026-11-09. #582의 설계 판단을 위한 자료이며 운영 구성·DNS·인증서·제공자 등록이 확인됐다는 뜻이 아니다. 공식 문서만 읽었고 계정, 배포, 인증서 발급, DNS 변경, 테스트, 설치는 수행하지 않았다. Next.js는 Context7에서 `/vercel/next.js`를 resolve한 뒤 문서와 소스 설명을 조회했다. 아래 최신 문서와 실제 고정 버전이 다르면 배포 버전의 동작을 우선 확인해야 한다.

## 1. 호스트 계약과 적용 경계

**이번 작업의 요구사항**은 공개 정본 `swiftregistry.io`, 사용자 `console.swiftregistry.io`, 운영자 `admin.swiftregistry.io`다. `www.swiftregistry.io`, `swiftregistry.net`, `www.swiftregistry.net`은 공개 정본으로 301한다. `app.swiftregistry.io`는 console의 새 RP 재등록이 검증될 때까지 제한적인 기존 복구 진입점으로 유지한다. registry와 artifact 호스트의 동작은 바꾸지 않는다. 이는 문서에서 발견한 현재 상태가 아니라 사용자가 정한 목표다.

별칭에서 공개 페이지로 이동시키는 정책과 인증 자격을 새 호스트로 이전하는 정책은 별도로 설계해야 한다. 이번 요구사항은 공유 부모 도메인 쿠키를 쓰지 않고, 자격 증명·제공자 callback query·요청 본문을 다른 호스트에 전달하지 않는 것이다. 따라서 단순한 모든 경로 `{uri}` 보존이나 app 전체를 console로 넘기는 규칙은 요구사항 충족의 근거가 될 수 없다. 허용할 공개 경로, query 처리, legacy 복구 경로를 명시한 뒤 제공자별 등록과 실제 클라이언트 검증을 별도로 남겨야 한다.

## 2. Caddy: 거부가 리다이렉트보다 먼저 실행되어야 한다

Caddy는 Caddyfile을 적힌 순서 그대로 실행하지 않는다. `route` 내부는 순서를 보존하며, `handle`은 서로 배타적이지만 내부 directive는 다시 정렬된다. 따라서 별칭에서 위험한 요청을 먼저 거부하려면 `route` 안에서 거부 → 허용된 이동 순서를 명시하거나 완전히 배타적인 matcher를 사용해야 한다. 들여쓰기와 파일상 위치만으로 선행 거부를 증명할 수 없다. [route 공식 문서](https://caddyserver.com/docs/caddyfile/directives/route)

`redir`의 기본값은 302이며 `permanent`는 301이다. 301/302는 클라이언트가 POST를 GET으로 바꾸는 것을 허용하고, 307/308은 메서드 보존 용도다. Caddy의 자동 HTTP→HTTPS 전환은 308이다. 따라서 301을 쓰면 본문이 안전하게 사라질 것이라고 가정해서는 안 된다. 별칭은 GET/HEAD 등 허용 메서드만 이동시키고 그 밖의 요청은 먼저 끝내는 정책이 필요하다. HTTP 진입점도 자동 308 뒤에만 거부하게 되는지 따로 확인해야 한다. [redir 공식 문서](https://caddyserver.com/docs/caddyfile/directives/redir), [method matcher](https://caddyserver.com/docs/caddyfile/matchers#method)

`reverse_proxy`는 기본적으로 들어온 메서드와 URI를 사용하고 Host 등 헤더를 전달한다. X-Forwarded 계열은 기본적으로 외부 입력을 그대로 신뢰하지 않는다. **버전 주의:** v2.11.0부터 HTTPS upstream의 Host를 upstream 호스트로 자동 변경한다. HTTP upstream, HTTPS upstream, unix socket을 같은 전제로 다루지 말아야 한다. 실제 버전과 transport를 고정하고 애플리케이션이 Host와 forwarded host 중 무엇을 신뢰하는지 확인해야 한다. 프록시 신뢰 범위는 확인된 중간 프록시만 포함하고, 요청 Host를 근거로 임의의 upstream이나 redirect 목적지를 만들지 않는 것이 이번 설계 요구다. [reverse_proxy 헤더·재작성 문서](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy#headers)

로컬 TLS fixture는 `tls <cert_file> <key_file>`로 제공한 테스트 인증서와 키를 사용하도록 설계할 수 있다. 공인 호스트 이름만 넣고 실행하면 Caddy의 자동 HTTPS가 공인 CA 발급을 시도할 수 있다. `tls internal`도 로컬 CA와 신뢰 저장소 관련 효과가 있으므로, 무발급 fixture에는 명시적 파일과 격리된 상태 경로를 사용하고 불필요한 자동 HTTPS 동작을 차단해야 한다. 설정 파싱 성공과 실제 TLS 요청 성공은 서로 다른 증거다. [tls 문서](https://caddyserver.com/docs/caddyfile/directives/tls), [Automatic HTTPS](https://caddyserver.com/docs/automatic-https)

액세스 로그는 Cookie, Set-Cookie, Authorization, Proxy-Authorization을 기본 마스킹하지만 URI query까지 자동으로 안전해지는 것은 아니다. `log_credentials`를 켜지 말고, `request>uri` query filter 또는 필드 삭제로 callback code·state·token을 보호해야 한다. 알려진 키 목록만 삭제하는 방식은 새 제공자 키를 놓칠 수 있다. 민감 진입점에서는 URI 필드 전체 제거도 검토하되 경로 수준의 운영 진단 가능성을 별도로 정한다. Referer와 사용자 지정 헤더도 독립 점검 대상이다. 이 로그 필터는 응답 Location이나 upstream 전달값을 정화하지 않는다. [로그 기본 마스킹·filter 문서](https://caddyserver.com/docs/caddyfile/directives/log)

### 추가 조사: 기본 비활성 import profile

`import hosts/{$HOST_MIGRATION_PROFILE:disabled}/*.caddy`는 공식 문서상 지원되는 조합이다. `import`는 구조 파싱 전에 확장되고, 정확한 파일 경로의 부재는 오류지만 glob의 매칭 결과가 비어 있는 것은 오류가 아니다. 상대 경로 기준은 프로세스 작업 디렉터리가 아니라 **그 import가 적힌 파일의 디렉터리**다. 컨테이너에 Caddyfile만 mount하면 별도 hosts 디렉터리는 자동으로 따라오지 않는다. [import 문서](https://caddyserver.com/docs/caddyfile/directives/import)

환경 변수는 token화·파싱보다 먼저 치환되므로 위 표현은 변수 미정의 시 `hosts/disabled/*.caddy`가 된 다음 glob이 처리된다. **고정 소스 근거:** v2.10.2 `allTokens`는 `Tokenize(replaceEnvVars(input), filename)`을 호출하고, `doImport`는 importing token 파일의 부모 경로와 합친 뒤 `filepath.Glob`을 호출한다. 빈 glob은 경고를 남기고 계속한다. `replaceEnvVars`는 `os.LookupEnv`에서 변수가 없을 때만 default를 쓰므로, 변수가 존재하지만 빈 문자열인 경우 `disabled`로 대체되지 않는다. [v2.10.2 parse.go L34–59, L83–90, L388–415](https://github.com/caddyserver/caddy/blob/v2.10.2/caddyconfig/caddyfile/parse.go), [환경 변수 공식 설명](https://caddyserver.com/docs/caddyfile/concepts#environment-variables)

이는 기본 비활성 선택의 문법 근거이며 운영 적용 증거는 아니다. `disabled`라는 이름 자체는 기능 스위치가 아니므로 해당 경로에 파일이 생기면 import된다. 반대로 활성 profile의 오타나 mount 누락도 빈 glob으로 조용히 진행할 수 있다. 활성화 단계에는 허용 profile 값과 기대 파일 존재를 별도 확인해야 한다. 임의 값은 경로·glob·여러 token으로 확장될 수 있으므로 신뢰된 배포 입력만 사용한다. 기존 site block과 중복 주소·충돌이 없는지도 별도 검증 대상이다. 실제 고정 Caddy 버전과 fixture 실행은 확인하지 않았다.

## 3. Docker Compose: 빌드 입력과 실행 입력을 구분한다

Docker의 ARG는 빌드 매개변수이며 runtime 환경을 자동 설정하지 않는다. ENV는 이미지에 남을 수 있다. 둘 다 비밀 전달 수단으로 부적절하므로 빌드 비밀은 secret mount, 실행 비밀은 서비스별 Compose secret 등 기존 안전한 경로를 사용한다. Compose secret은 Linux 컨테이너에서 `/run/secrets/<name>` 파일로 제공되며, 애플리케이션이 그 파일을 읽도록 구현되어야 한다. 선언만으로 임의 환경 변수가 자동 변환되지는 않는다. [Build variables](https://docs.docker.com/build/building/variables/), [Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

컨테이너 값은 CLI `run -e`, interpolation을 거친 environment/env_file, environment, env_file, 이미지 ENV의 우선순위를 고려해야 한다. 호스트 shell과 `.env`에 값이 존재하는 것만으로 컨테이너에 전달되지는 않는다. 이번 변경에서는 빌드 시 공개 URL, 내부 API 주소, 실행 시 제공자 설정이 어느 경로로 들어가는지 표로 고정해야 한다. [Compose 환경 변수 우선순위](https://docs.docker.com/compose/how-tos/environment-variables/envvars-precedence/)

`docker compose config`는 여러 `-f` 파일을 병합하고 변수를 치환한 실제 모델을 렌더링한다. 다만 출력과 `--environment`는 민감 값을 노출할 수 있어 원문을 이슈에 붙이면 안 된다. `-q`, 이미지 목록, 비밀을 제외한 선택 필드 비교가 적합하다. 최신 문서의 digest lock 옵션은 설치된 Compose 지원 여부를 먼저 확인해야 한다. **설계상 rollback 단위**는 이미지 digest 하나가 아니라 그 이미지가 기대하는 Caddy/Compose 설정, 비밀 참조, 빌드 시 공개 주소까지 포함한 묶음이다. 같은 태그를 다시 pull하거나 새 환경으로 과거 이미지만 실행하는 것으로 재현성을 보장할 수 없다. [Compose config](https://docs.docker.com/reference/cli/docker/compose/config/)

## 4. Next.js: 이름보다 평가 시점이 중요하다

`NEXT_PUBLIC_*`는 `next build`에서 클라이언트 JavaScript에 인라인되어 고정된다. 빌드된 이미지를 다른 환경으로 옮기거나 runtime environment만 변경해도 브라우저 URL은 바뀌지 않는다. 공개 URL 변경은 해당 build 입력과 산출물 digest를 연결해서 기록해야 한다. `next.config`의 `env`도 비밀 저장소로 쓰면 안 된다. [Next.js 환경 변수 가이드](https://nextjs.org/docs/app/guides/environment-variables)

`API_INTERNAL_URL`은 Next.js의 예약된 특별 변수가 아니라 프로젝트가 해석하는 이름이다. 서버 요청 시 읽는 코드와 `next.config`의 `rewrites()` destination을 구성할 때 읽는 코드는 평가 시점이 다르다. Context7이 지시한 최신 canary 소스에서는 build가 rewrites를 routes manifest에 직렬화하고 production router가 그 manifest를 읽는다. 따라서 rewrite destination의 runtime 변경 가능성을 이름만 보고 판단하면 안 된다. **버전 한계:** canary 소스 설명은 저장소 고정 버전의 실행 증명이 아니다. 해당 빌드의 manifest에서 비밀 없는 destination과 실제 upstream을 검증해야 한다. [rewrites 문서](https://nextjs.org/docs/app/api-reference/config/next-config-js/rewrites), [manifest 생성 소스](https://github.com/vercel/next.js/blob/canary/packages/next/src/build/generate-routes-manifest.ts), [production router 소스](https://github.com/vercel/next.js/blob/canary/packages/next/src/server/lib/router-utils/filesystem.ts)

## 5. ACME: fixture와 staging과 운영 발급은 별도 단계다

Let's Encrypt는 개발 중 production 대신 staging 사용을 권장한다. staging endpoint는 `https://acme-staging-v02.api.letsencrypt.org/directory`이며 계정도 환경별로 나뉜다. staging은 실제 ACME 상호작용을 수행하는 환경이므로, 외부 부작용 없는 fixture와 같지 않다. 이번 조사에서는 어느 환경에도 발급 요청을 하지 않았다. [Staging Environment, 2026-04-10 갱신](https://letsencrypt.org/docs/staging-environment/)

운영 제한은 계정·도메인·동일 identifier 집합·인증 실패 등 여러 축이다. 반복 실패를 재발급이나 폐기로 해결하려 하지 말아야 한다. 폐기는 소비한 quota를 되돌리지 않는다. ARI를 사용하는 갱신과 기존 identifier 집합 기반 갱신의 면제 조건도 다르므로 현재 Caddy/ACME 클라이언트가 ARI를 사용한다고 추정하지 않는다. 인증서 상태 저장소와 갱신 가능성을 보존하고 새 호스트 발급, 만료 감시, rollback 시 인증서 접근을 각각 확인해야 한다. [Rate Limits, 2026-08-05 갱신](https://letsencrypt.org/docs/rate-limits/)

## 6. Route 53: 기존 zone의 제한된 변경만 준비한다

조회 단계는 기존 zone을 식별하고 public/private 구분, NS 위임, 관련 A/AAAA/CNAME/alias, TTL을 읽는 것이다. ListHostedZones는 최대 100개, ListResourceRecordSets는 최대 300개씩 반환하므로 pagination을 완료해야 한다. 이번 조사에서는 실제 계정 inventory를 실행하지 않았으며 zone 존재도 단정하지 않는다. [ListHostedZones](https://docs.aws.amazon.com/Route53/latest/APIReference/API_ListHostedZones.html), [ListResourceRecordSets](https://docs.aws.amazon.com/Route53/latest/APIReference/API_ListResourceRecordSets.html)

UPSERT는 없으면 만들고 있으면 갱신한다. 변경 batch는 전체 성공 또는 전체 실패지만, 잘못된 값을 넣는 사고까지 방지하지는 않는다. 원본 record set을 보존하고 허용한 이름·type만 변경할 계획을 만들어야 한다. `GetChange`의 INSYNC는 Route 53 권한 서버 반영 완료를 의미하며 외부 recursive cache 만료나 HTTPS·인증 성공을 뜻하지 않는다. [ChangeResourceRecordSets](https://docs.aws.amazon.com/Route53/latest/APIReference/API_ChangeResourceRecordSets.html), [GetChange](https://docs.aws.amazon.com/Route53/latest/APIReference/API_GetChange.html)

쓰기 권한은 대상 hosted-zone ARN과 normalized record names, record types, actions 조건으로 제한할 수 있다. read-only 조사와 변경 실행 권한은 분리하고, 기존 zone 조회를 위해 생성·삭제·도메인 등록·health check 권한까지 부여하지 않는다. 조건값의 소문자·trailing dot 등 정규화 규칙도 문서대로 적용해야 한다. [Route 53 세분화 IAM 조건](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/specifying-conditions-route53.html)

비용 금지는 별도 수용 조건이다. Route 53은 hosted zone과 DNS query 등에 과금하며 새 zone은 생성 시 과금될 수 있다. 기존 zone에 record를 추가한다고 모든 비용이 0이라고 단정하지 말고, 새 zone·LB·health check·resolver·도메인 등록 없이 가능한 경로를 먼저 확정한다. DNS는 HTTP 301을 만들지 않으므로 별칭 DNS와 Caddy HTTPS/redirect가 함께 준비되어야 한다. [Route 53 가격](https://aws.amazon.com/route53/pricing/)

## 미검증으로 남겨야 할 항목

이 자료는 현재 DNS·인증서 SAN·Caddy 버전·Compose 버전·이미지 digest·실제 env·provider callback 등록·새 RP 재등록 성공·SwiftPM/CLI 호환성을 증명하지 않는다. 별칭의 일반 GET뿐 아니라 인증 query, POST 본문, 임의 Host, 위조 forwarded header, legacy 복구, HTTP/HTTPS 각각의 응답을 구현 검증 단계에서 확인해야 한다. 특히 제공자 등록과 RP 변경은 인프라 redirect 성공으로 대체할 수 없다. 비용 발생 작업, 배포, 브라우저/VoiceOver 검증은 이 조사 범위에서 제외했다.
