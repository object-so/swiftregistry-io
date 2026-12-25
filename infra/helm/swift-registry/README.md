# Swift Registry 기본 스택 차트

Phase 15 [#128](https://github.com/object-so/swiftregistry-io/issues/128)의 스켈레톤이다.
기존 `d649e6e` 후보에서 내장·외부 합성 입력의 Helm 4.3.1 lint/template와 Caddy 해석을 검증했다.
이후 추가한 artifact HTTPS·Secret 전달·client IP 신뢰 변경은 새 후보의 Helm/Caddy 실행 전이며 이전 결과를 승계하지 않는다.
실행 SHA·검증 범위·회수 근거는 [준비 PR](https://github.com/object-so/swiftregistry-io/pull/450)에 기록한다.
아래 명령은 재현 절차이며 Kubernetes 설치·실제 backend·TLS·복구 성공을 뜻하지 않는다.
kind 합성 설치 결과는 [r5 plan](../../../docs/r5-enterprise/plan.md)에 있다. 공개 HTTPS 다운로드 경로가 없어 API는 Ready가 되지 않았다.
Phase 14 선행 수용·현재 head 기술 게이트·고객 입력/실증 전에는 운영 준비 완료로 표시하지 않는다.

## 범위와 전제

기존 패스키 DB를 새 서버 이미지로 이관할 때는 원래 등록 RP를 확인해
`api.existingPasskeyRPID`에 호스트명만 지정한다(예: `previous-console.example.test`).
새 console RP나 URL을 추측해서 넣지 않는다. API와 migration Job은 같은 불변 ConfigMap에서
`PASSKEY_EXISTING_RP_ID`를 읽는다. 기본값은 빈 문자열이며, 기존 키가 있는데 값을 생략하면
서버 마이그레이션이 해당 키를 변경하기 전에 실패한다. 혼합·불명확한 RP 이력은 별도 조사한다.
이 값은 기존 키의 출처를 보존하기 위한 입력이다. Helm의 인증 호스트·IdP·웹 빌드 전체 전환이나
실제 Kubernetes 업그레이드 성공을 뜻하지 않으며, #587의 환경별 전환·복구 검증을 따른다.

API·Worker, 선택적 단일 인스턴스 PostgreSQL/Redis/MinIO, migration/bootstrap Job,
registry·내장 artifact 호스트를 분리한 gateway·선택적 TLS Ingress와 NetworkPolicy를 정의한다.
각 데이터 서비스의 `enabled: false`는 외부 관리형 서비스를 사용하는 모드다.
새 의존 서브차트를 다운로드하지 않는다. 이미지 pin은 루트 `docker-compose.prod.yml` 기준이며
보안 게이트 통과나 모든 플랫폼의 UID/파일 권한 호환성을 증명하지 않는다.

대시보드·마케팅 Web은 `web.enabled: true`일 때만 배포하며 기본값은 비활성이다. 이 차트의 Ingress는 Web을 연결하지 않으므로
app 호스트의 TLS와 라우팅은 운영자가 따로 준비한다.
SSO/SCIM·SIEM·백업 서비스·에어갭 설치기는 이 기본 스택에 포함하지 않는다.
registry 호스트는 관리 API 접두사를 404로 거부한다. API Service를 별도 공개 Ingress에 직접 연결하지 않는다.
관리 경로를 공개할 필요가 있으면 app 호스트·인증·CSRF 계약을 별도로 검토한다.

한 release에 전용 namespace와 승인된 context를 사용한다. namespace 생성 권한·StorageClass·
CNI·Ingress controller·TLS Secret·이미지 pull 자격증명은 운영자가 준비한다.
Pod의 ServiceAccount token은 자동 마운트하지 않는다. 사설 이미지 pull은 해당 namespace의
ServiceAccount/imagePullSecrets 계약을 별도로 검증한다. Chart가 레지스트리 토큰을 생성하지 않는다.

## 필수 입력과 시크릿

| 값 | 의미 |
|---|---|
| `fullnameOverride` | resource prefix. 기본 release/chart 조합이 32자를 넘으면 명시적으로 짧게 지정 |
| `registryHost` | 승인된 소문자 FQDN. scheme/port/path 없이 입력 |
| `artifactHost` | 내장 저장소에서 필수인 별도 소문자 FQDN. `registryHost`와 달라야 하며 scheme/port/path 없이 입력 |
| `existingSecret` | 같은 namespace의 **불변 개정판 Secret 이름**. 실제 값은 values나 Git에 넣지 않음 |
| `images.server` | 승인된 server prebuilt `repository@sha256:digest`. CLI/API/Worker 바이너리 계약을 함께 확인 |
| `postgresql.enabled`, `redis.enabled`, `objectStorage.enabled` | 내장 StatefulSet 또는 외부 backend 선택 |
| `objectStorage.externalEndpoint` | 외부 모드의 승인된 HTTP(S) host/port. 자격증명·query·경로를 넣지 않음 |
| `objectStorage.downloadEndpoint` | 외부 저장소의 선택적 HTTPS 다운로드 origin. 비어 있으면 HTTPS `externalEndpoint`를 사용. HTTP backend에는 workload 활성화 전 반드시 별도 HTTPS origin 필요 |
| `objectStorage.region`, `bucket` | API와 bootstrap이 사용하는 같은 리전·버킷 |
| `ingress.*` | 검증한 controller class·기존 TLS Secret·annotations. 기본 비활성 |
| `ingress.artifactTLSSecretName` | 내장 모드 Ingress의 artifact 호스트용 기존 TLS Secret. registry와 같은 Secret을 쓸 때도 이름을 명시 |
| `networkPolicy.*` | CNI enforcement·DNS/controller labels·외부 서비스 CIDR. 설정을 no-outbound 증거로 세지 않음 |
| `networkPolicy.downloadEgressCIDRs` | egress 격리와 workloads를 함께 켤 때 필수. API의 공개 다운로드 readiness 경로가 사용하는 승인된 목적지 CIDR |
| `gateway.trustedProxyCIDRs` | 실제 TCP peer인 TLS-front 프록시의 검증된 IPv4 또는 hex IPv6 CIDR 목록. `/0`·`private_ranges`·호스트명·와일드카드 금지 |
| `web.appHost`, `web.publicHost` | 앱과 공개 사이트의 호스트 이름. API·Worker의 `APP_ORIGIN`과 API의 `DASHBOARD_ALLOWED_ORIGINS`·`PUBLIC_READ_ALLOWED_ORIGINS`·`PUBLIC_HOST`를 만든다. `web.enabled`가 false여도 적용한다. 비워 두면 서버는 허용 오리진으로 공개 SaaS 호스트(`app.swiftregistry.io`, `swiftregistry.io`)를 사용하므로 자체 설치에서는 `web.appHost`를 지정한다 |
| `mail.provider` | `disabled`(기본), `smtp`, `ses` 중 하나. API와 Worker에 같은 설정을 전달한다. 켜면 `mail.from`과 `web.appHost`가 필수이고, `smtp`는 `mail.smtp.host`도 필수다. egress 격리를 켰다면 메일 서버 주소를 `networkPolicy.allowedEgressCIDRs`에 넣는다 |
| `mail.smtp.*`, `mail.sesRegion` | SMTP 호스트·포트·TLS 방식(`starttls` 또는 `tls`)과 SES 리전. 사용자명과 비밀번호는 `existingSecret`에서만 읽는다 |
| `api.trustForwardedFor` | 기본 false. workloads 활성화 시 true를 명시하고 gateway의 단일 검증 client IP 전달과 함께 사용 |

내장 모드는 `S3_DOWNLOAD_ENDPOINT=https://<artifactHost>`와 path-style 서명을 사용한다.
`objectStorage.forcePathStyle: true`가 필수이며 관리 경로와 충돌하는 artifact bucket 이름 `minio`는 거부한다.
내장 모드에서 `downloadEndpoint`를 별도로 지정하지 않는다. 외부 모드의 endpoint는 자격증명·query·fragment·
객체 경로 없는 HTTPS origin이어야 하며 명시적 포트는1..65535다. virtual-host 외부 저장소는 버킷을 붙인
호스트의 DNS·TLS·네트워크 경로도 고객 환경에서 확인한다. 이 입력은 모든 설치 단계에서 같은 값으로 유지한다.

Secret key 이름은 `secretKeys`로 매핑하며 기본 이름은 다음과 같다.

| 소비자 | 필요한 key |
|---|---|
| API / migrate | `database_url`, `token_hash_pepper`, `s3_access_key_id`, `s3_secret_access_key`, `redis_url` |
| Worker | `database_url`, `token_hash_pepper`, `redis_url`만 참조. MinIO root를 투영하지 않음 |
| API / Worker, `mail.provider: smtp` | `smtp_username`, `smtp_password` |
| API / Worker, `mail.provider: ses` | `ses_access_key_id`, `ses_secret_access_key` |
| 내장 PostgreSQL | `postgres_password` |
| 내장 Redis | `redis_password` |
| 내장 MinIO | `minio_root_user`, `minio_root_password` |
| 내장 MinIO bootstrap | MinIO root 두 key와 API S3 두 key |

`database_url`은 backend 모드와 실제 DB 사용자/비밀번호/DB 이름을 모두 일치시켜 제공한다.
`redis_url`도 두 모드 모두 필요하다. 내장 Redis는 `redis_password`를 요구하며 URL의 비밀번호와 같아야 한다.
사용자명·비밀번호의 URL 인코딩을 확인한다. Chart는 Secret 값을 읽어 이 일치를 검사하지 않는다.
내장 host는 `<prefix>-postgres:5432`, `<prefix>-redis:6379`, `<prefix>-minio:9000`다.
다른 namespace의 외부 서비스는 전체 DNS/endpoint와 TLS·권한을 확인한다.

Secret은 운영자가 안전한 파일/비밀 관리 경로로 미리 만들고 `immutable: true` 개정판으로 관리한다.
같은 이름의 값을 덮어써도 시작 시 읽은 애플리케이션 자격증명은 자동 재적용되지 않는다.
회전 시 새 이름·필요한 새 runID·대상 계정 변경 범위를 검토하고 이전 개정판/복구 지점을 보존한다.
코드 변경과 DB/MinIO root 계정 회전을 섞어 자동 복구된다고 가정하지 않는다.
클러스터 관리자·Pod exec 권한자는 비밀을 읽을 수 있으며 Secret 투영이 그 경계를 없애지 않는다.

MinIO bootstrap의 root/API 자격증명 네 파일은 각각 비어 있지 않은 최대2048바이트 값이어야 한다.
MC의 한 줄 stdin reader가 값을 자르거나 나누지 않도록 NUL·CR·LF·TAB·DEL 등 ASCII 제어문자를 거부한다.
파일 끝 newline도 제거해 허용하지 않으므로 Secret을 만들 때 trailing newline을 넣지 않는다.
stdin에는 공백·따옴표·backslash를 그대로 전달하며 API access key의 기존 예약문자 제한은 별도로 적용한다.
MinIO는 root 환경 변수의 양끝 공백을 제거하므로 root 사용자명·비밀번호에는 양끝 공백을 넣지 않는다.
이는 MC 입력 손실과 별개다. root 값의 내부 공백·따옴표·backslash와 API secret의 양끝 공백은 실제 인증으로 검증했다.
alias 및 사용자 생성의 비밀번호/secret은 argv가 아닌 두 줄 stdin으로 전달한다.
내장 Redis도 빈 값·ASCII 제어문자·trailing newline을 거부하고 비밀번호의 quote/backslash를 설정 문법에 맞게 escape한다.
Redis는 비밀번호가 없는 argv로0600 `/tmp/redis-auth.*` 설정 파일을 읽는다. 이 파일은 Pod 전용 `emptyDir`의
생존기간 동안 존재할 수 있으며 컨테이너 재시작만으로 삭제됐다고 가정하지 않는다. Pod 제거 시 함께 회수되며 PVC에는 쓰지 않는다.

## Compose 환경 변수와의 차이

[프로덕션 Compose](../../../docker-compose.prod.yml)의 API, Worker, Web이 받는 환경 변수 가운데 이 차트가 전달하지 않는 항목은 아래가 전부다.
`scripts/tests/test_helm_compose_contract.py`가 두 구성을 비교하며, 차트에도 없고 이 표에도 없는 변수가 생기면 실패한다.
차트에 추가된 변수나 Compose에서 사라진 변수가 표에 남아 있어도 실패한다.
`BILLING_ENABLED`, `OSV_SCAN_ENABLED`, `SIGNUP_ENABLED`는 차트가 `false`로 고정해 전달한다.

| 변수 | 대상 | 제외한 이유 |
|---|---|---|
| `SECRETS_REV` | API, Worker | Compose가 시크릿 파일 변경을 감지하는 값이다. 차트는 새 이름의 `existingSecret`으로 Pod를 교체한다 |
| `TOSS_SECRET_KEY_FILE` | API, Worker | 자체 설치에서는 결제를 사용하지 않는다. `BILLING_ENABLED=false`이면 결제 기능이 이 값을 쓰지 않는다 |
| `TOSS_WEBHOOK_SECURITY_KEY_FILE` | API, Worker | 위와 같다 |
| `BILLING_KEY_ENCRYPTION_KEY_FILE` | API, Worker | 위와 같다 |
| `SMTP_USERNAME` | API, Worker | 사용자명을 Secret 파일로만 전달하므로 `SMTP_USERNAME_FILE`을 사용한다 |
| `SOCIAL_GITHUB_ENABLED` | API | 소셜 로그인용 자격 증명 입력이 차트에 없다. 값이 없으면 서버는 소셜 로그인을 비활성으로 둔다 |
| `SOCIAL_GITHUB_CLIENT_ID` | API | 위와 같다 |
| `SOCIAL_GITHUB_CLIENT_SECRET_FILE` | API | 위와 같다 |
| `SOCIAL_GOOGLE_ENABLED` | API | 위와 같다 |
| `SOCIAL_GOOGLE_CLIENT_ID` | API | 위와 같다 |
| `SOCIAL_GOOGLE_CLIENT_SECRET_FILE` | API | 위와 같다 |
| `ADMIN_ORIGIN` | API, Web | gateway에 운영자 콘솔 호스트가 없고 registry 호스트는 운영자 API를 404로 거부한다. 값이 없으면 운영자 인증 경로를 등록하지 않는다 |
| `TRUSTED_PUBLISHING_ENABLED` | API, Worker | 게시자 등록은 운영자 콘솔에서 활성화해야 하는데 차트는 콘솔을 제공하지 않는다 |
| `LEGACY_APP_ORIGIN` | API | 기존 공개 서비스의 앱 도메인을 옮길 때만 쓰는 값이다 |
| `LEGACY_APP_ORIGIN_UNTIL` | API | 위와 같다 |
| `SIGNING_CA_KEY_FILE` | API | 서버는 쓰기 권한이 없는 일반 파일만 받는다. Kubernetes Secret 볼륨의 파일이 이 검사를 통과하는지는 미확인이다. 값이 없으면 레지스트리 CA의 인증서 발급을 사용할 수 없다 |
| `SIGNING_CA_CERT_FILE` | API | 위와 같다 |
| `SIGNING_CA_PREVIOUS_CERTS_FILE` | API | 위와 같다 |
| `RELEASE_PROVENANCE_TRUST_FILE` | API | 신뢰 파일을 마운트하는 입력이 차트에 없다. 값이 없으면 서버는 출처 증명 설정을 불러오지 않는다 |
| `SUPPLY_CHAIN_OSV_SCAN_ENABLED` | Worker | 외부 취약점 조회를 끈 상태로 배포한다. 차트는 `OSV_SCAN_ENABLED`도 `false`로 고정한다 |
| `SUPPLY_CHAIN_OSV_SNAPSHOT_FILE` | Worker | 서명된 취약점 스냅샷을 마운트하는 입력이 차트에 없다 |
| `SUPPLY_CHAIN_OSV_SNAPSHOT_PUBLIC_KEY_FILE` | Worker | 위와 같다 |
| `LEGAL_PUBLISHED` | Web | 값이 없으면 웹이 `/legal`의 약관, 개인정보, 환불 문서를 공개한다. Compose도 기본값이 비어 있어 결과가 같다. 이 문서를 숨기는 입력은 차트에 없다 |
| `NEXT_PUBLIC_DEFAULT_LOCALE` | Web | 값이 없으면 한국어를 기본 언어로 사용한다. Compose의 기본값도 `ko`다 |
| `ALLOW_SINGLE_HOST_DEV` | Web | 로컬 개발에서만 쓰는 예외다. Compose는 빈 값으로 꺼 두고 차트는 전달하지 않는다 |

## 단계별 시험 설치

다음은 **운영자용 절차**다. 사설 이미지 pull 실패 뒤 이미지를 고치면 StatefulSet Pod를 직접 지워야 새 리비전으로 넘어간다. `chart_context`, `chart_namespace`, `chart_values`, `chart_run_id`를
승인된 시험 context·전용 namespace·저장소 밖의 비밀 없는 고객 values 파일·새 DNS label runID로 먼저 정한다.
runID는 16자 이하이며 실패/업그레이드/DB 대상 변경마다 새 관측 실행을 구분한다.
기존 실행이 실패한 이유를 고치지 않고 ID만 바꿔 반복하지 않는다.

1. **Backend**: API·Worker·Job을 비활성화해 데이터 서비스 readiness와 Secret 접근을 먼저 관측한다.

```bash
: "${chart_context:?승인된 시험 context 필요}" "${chart_namespace:?전용 namespace 필요}" "${chart_values:?고객 values 파일 필요}"
helm upgrade --install registry infra/helm/swift-registry \
  --kube-context "$chart_context" --namespace "$chart_namespace" --create-namespace \
  -f "$chart_values" --set workloads.enabled=false --set migration.enabled=false \
  --set objectStorage.bootstrap.enabled=false --wait --wait-for-jobs
```

2. **Migration/bootstrap**: backend가 실제 준비된 뒤 같은 버전·values로 Job만 시작한다.
내장 object storage일 때만 bootstrap을 켠다. 외부 모드에서는 그 저장소에 계정/버킷이 준비됐음을 별도로 확인한다.

```bash
: "${chart_run_id:?새 실행 식별자 필요}"
helm upgrade registry infra/helm/swift-registry \
  --kube-context "$chart_context" --namespace "$chart_namespace" -f "$chart_values" \
  --set workloads.enabled=false --set migration.enabled=true --set-string migration.runID="$chart_run_id" \
  --wait --wait-for-jobs
```

내장 MinIO를 쓰면 두 번째 단계의 고객 values에서 `objectStorage.bootstrap.enabled: true`를 지정한다.
외부 저장소이면 false를 유지한다. 첫 단계의 CLI false는 두 번째 명령에 자동 승계되지 않는다.
실제 `<prefix>-migrate-<runID>` 및 해당 MinIO Job의 `Complete`와 실패 로그를 확인한다.
`runID`·enabled 값이나 Helm 명령을 입력했다는 사실은 Job 완료 증거가 아니다.
실패하면 다음 단계로 진행하지 않는다. Job의 `backoffLimit`은 0이며 상태를 보존한다.

3. **Workloads**: Job 완료·DB schema·오브젝트 접근을 확인한 뒤 같은 runID와 정확히 같은 입력으로 활성화한다.

```bash
helm upgrade registry infra/helm/swift-registry \
  --kube-context "$chart_context" --namespace "$chart_namespace" -f "$chart_values" \
  --set workloads.enabled=true --set migration.enabled=true --set-string migration.runID="$chart_run_id" \
  --wait --wait-for-jobs
```

내장 모드에서는 bootstrap enabled도 같은 true를 유지한다. 완료된 Job의 pod spec을 바꾸지 않는다.
Job은 keep 정책으로 남으므로 이미지·Secret 참조·설정이 바뀌면 새 runID가 필요하다.
API 환경 ConfigMap은 내용 해시 이름의 불변 개정판이고, bootstrap ConfigMap은 runID별로 보존한다.
Gateway ConfigMap도 내용 해시 개정판이며 변경 시 새 Pod 설정을 사용한다.
같은 runID의 bootstrap 내용을 바꾸지 않는다. 이전 Job·ConfigMap·values/Secret 개정판도 관측·복구 기록에 포함한다.
실패한 migration의 부분 효과·DB 호환성을 먼저 판단하고 기계적인 재실행이나 `helm rollback`으로 덮지 않는다.
Chart는 migration 완료를 controller 수준에서 API 시작과 원자적으로 결속하지 않는다.
관측된 Job 완료 후 활성화하는 위 절차가 필요하며 자동 무중단 업그레이드·schema 역전을 보장하지 않는다.

## 헬스·게이트웨이·네트워크

API는 실제 `/healthz` liveness와 `/readyz` DB/Redis/S3 readiness를 사용한다.
readiness의 경로와 응답 제한 5초는 Compose의 API healthcheck와 같다.
Compose와 마찬가지로 Worker에는 HTTP probe가 없으며 Pod Ready는 업무 처리 성공이 아니다. 실제 처리·실패 관측을 확인한다.
PostgreSQL은 Alpine pin의 UID/GID 70과 별도 PGDATA 하위 경로를 사용한다. 다른 image/CSI·platform으로
바꾸면 사용자·volume ownership·Secret 파일 접근을 다시 검증한다. 임의 UID 호환성을 주장하지 않는다.
Redis probe는 인증한 `PONG`만 성공으로 인정한다. MinIO는 내부 health endpoint를 사용한다.
startup probe의 범위는 실측 기동 시간에 맞춰 시험해야 하며 현재 값의 운영 적합성은 미검증이다.

공개 Ingress는 gateway만 가리키며 TLS Secret을 요구한다. Ingress를 켜려면 NetworkPolicy와
검증된 controller namespace/pod labels가 필요하다. Controller는 Host를 보존하고 `X-Forwarded-Proto`를
클라이언트 입력과 무관하게 덮어써야 한다. Gateway는 registry FQDN·HTTPS 표식만 받아 관리 경로는 404,
그 밖의 host는 404, HTTPS 표식이 없는 registry 요청은 400으로 거부한다.
내장 모드에서는 Ingress의 registry/artifact 두 host와 각 TLS Secret을 명시하며 같은 gateway Service로 연결한다.
artifact 호스트는 GET/HEAD·artifact bucket 객체 경로·SigV4 query 필드를 갖춘 요청만 MinIO에 전달한다.
실제 서명·만료·권한 검증은 MinIO가 담당하고 unsigned/write·버킷 루트·`/minio` 관리 경로는 gateway에서 거부한다.
서명에 쓰인 Host/path/query를 변경하지 않고 Authorization/Cookie는 제거하며 다운로드 응답은 `private, no-store`다.
외부 저장소 모드에서는 이 내장 artifact route를 비활성화하고 외부 HTTPS 다운로드 경로를 사용한다.
HTTP 차단/안전한 HTTPS redirect·인증서/SNI·중복/위조 forwarded header를 실제 edge에서 검증한다.
TLS Secret이나 header matcher만으로 외부 연결의 TLS를 증명하지 않는다.

Ingress를 쓰지 않는 외부 TLS 프록시 모드도 같은 client IP 계약을 따른다. workloads를 활성화하려면
검증한 `gateway.trustedProxyCIDRs`와 `api.trustForwardedFor: true`를 모두 명시해야 한다.
기본 backend 준비 단계는 workloads=false·API 신뢰=false를 유지한다. Caddy는 실제 연결 peer가 지정 CIDR에
속할 때만 XFF를 신뢰하고 `trusted_proxies_strict`로 오른쪽부터 체인을 검사한다. API로는
`{http.vars.client_ip}` 하나만 XFF에 덮어써 전달하며 별도 `Forwarded` 헤더는 제거한다.
클라이언트가 넣은 왼쪽 spoof 주소를 그대로 전달하거나 모든 고객을 gateway의 한 IP로 묶는 구성을 수용하지 않는다.

이 설정의 전제는 TLS-front→gateway→API 진입 경로다. API ClusterIP를 직접 공개하거나 별도 Ingress·LoadBalancer에
연결하지 않는다. 방화벽·CNI·NetworkPolicy로 외부 비신뢰 Pod가 API에 직접 접근해 XFF를 주입할 수 없는지 확인한다.
CIDR은 프록시 전체의 광범위한 private 네트워크 대신 실제 검증한 peer 범위로 한정하고, 프록시 추가·SNAT 변경 시 다시 대조한다.
Namespace 관리자·같은 release의 신뢰된 Pod·Pod exec 권한자는 이 경계를 우회할 수 있다. CIDR 목록이나 label만으로
그 주체를 격리했다고 주장하지 않는다. 실제 두 client의 rate-limit 분리·감사 IP와 위조된 XFF/Forwarded의 무효화를 검증한다.

Gateway access·기본 runtime logger 모두 요청 headers·URI 전체와 응답 headers·구조화 error/err_trace를 로그에서 제외한다.
따라서 query 이름을 알지 못해도 URI query나 임의 header 값이 해당 필드로 남지 않는다.
경로·header 기반 로그 조사는 제공하지 않으며 status·duration 등으로 관측한다. Caddy의 기본 `msg` 필드는
filter 대상이 아니므로, 실제 고정 이미지의 오류·비정상 요청·부팅 로그에서 합성 자격정보가 없는지 확인하는 게이트는 남아 있다.

Gateway→API 및 내장 데이터 통신은 현재 HTTP/TCP 기본 스택이다. 전 구간 TLS/mTLS를 제공한다고 주장하지 않는다.
클러스터 기본·추가 NetworkPolicy는 합집합이므로 외부 정책이 격리를 넓힐 수 있다.
DNS/Ingress labels·외부 CIDR·CNI를 대조하고 실제 차단을 시험한다. Namespace 관리자나 악성 co-release Pod에
대한 보안 경계를 label만으로 보장하지 않는다. 네트워크 정책을 서버의 애플리케이션 no-outbound 정책과 혼동하지 않는다.

API `/readyz`는 내부 S3 접근뿐 아니라 공개 HTTPS 다운로드 endpoint에 서명 GET을 보내
알려진 부재 키의404 `NoSuchKey`를 요구한다. 공개 DNS·TLS terminator·Ingress와 gateway→MinIO 경로가 준비돼야 한다.
gateway `/_gateway/ready`는 API·MinIO에 의존하지 않고200을 반환하므로 API readiness와 순환하지 않는다.
같은 release의 양방향 Pod 규칙은 gateway→MinIO를 허용한다. 별도의 API 전용 egress 규칙은
`downloadEgressCIDRs`와 endpoint 포트를 사용한다. 외부 backend용 `allowedEgressCIDRs`와 구분해 준비한다.
공개 LB/Ingress의 실제 주소·Pod 주소와 Service DNAT 전후의 CNI 정책 적용을 확인한다.
CIDR을 입력했다는 사실은 공개 readiness의 도달·TLS·정책 enforcement 증거가 아니다.

내장 MinIO는 이 release 전용이다. Bootstrap은 정본 서비스 계정/정책 준비를 재사용하며
기존 API 사용자를 교체·비활성화할 수 있으므로 다른 앱이 사용하는 MinIO에 적용하지 않는다.
외부 모드는 bootstrap을 생성하지 않는다. 버킷·자격증명·CA·최소 권한·접근 거부는 고객 준비 항목이다.

## 정적 검증 절차와 남은 게이트

`examples/*.json`은 **렌더 검사용 합성 입력**이다. 서버 digest가 0으로 채워진 가짜 이미지이므로 설치하지 않는다.
아래 명령으로 검증을 재현한다. 변경한 SHA에서 도구·버전·stdout/오류·전체 결과를 기록한다.

```bash
helm lint infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-builtin.json
helm template registry infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-builtin.json
helm lint infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-builtin-ingress.json
helm template registry infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-builtin-ingress.json
helm lint infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-external.json
helm template registry infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-external.json
helm lint infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-external-http.json
helm template registry infra/helm/swift-registry -f infra/helm/swift-registry/examples/render-external-http.json
```

렌더 출력에도 경로·호스트 metadata가 있으므로 공개 CI 로그에 고객 값을 출력하지 않는다.
기본 빈 host/Secret, floating image, 잘못된 endpoint·runID·controller 범위는 거부되는지도 대조한다.
artifact host 누락·registry와 중복, artifact TLS Secret 이름 누락, HTTP backend의 HTTPS 다운로드 누락,
내장 virtual-host 모드·예약 bucket, 격리 모드의 download egress 누락도 거부해야 한다.
합성 입력의 JSON schema 검사만으로 Helm 조건문·Caddy 해석·실제 HTTP 경로가 실행됐다고 표시하지 않는다.
workloads 활성화 시 trusted proxy 누락·blanket CIDR·API XFF 신뢰=false도 거부해야 한다.
이후 승인된 Kubernetes API의 dry-run·실제 설치·health·인증/인가·publish/resolve·private archive와
TLS/HTTP/egress·모든 backend 조합·upgrade/중단/분리 복구를 검증한다.
기존 [Compose](../../../docker-compose.prod.yml)·[보안 정책](../../../SECURITY.md)·
[백업 절차](../../../docs/operations/backup.md)와 대조하고 실제 RPO/RTO·복구 입력을 확보한다.
PVC·백업·이전 Secret과 Job 증거를 prune하거나 실패한 운영 데이터를 지우지 않는다.

- [ ] Helm lint/template와 Kubernetes/Caddy schema·해석 검증
- [ ] 고객/플랫폼별 내장·외부·혼합 모드 및 단계별 설치/upgrade 실증
- [ ] Secret 회전·권한/네트워크 거부·중단/분리 복구·운영 관측
- [ ] 독립 감사·현재 head PR 게이트·Phase 14 종료·현재 goal의 자율 결정 기록

구조·문서·합성 shell 검사는 실제 렌더링·클러스터 성공을 대신하지 않는다.
공식 근거: [Helm charts/schema](https://helm.sh/docs/topics/charts/),
[Kubernetes NetworkPolicy](https://kubernetes.io/docs/concepts/services-networking/network-policies/),
[Caddy matchers](https://caddyserver.com/docs/caddyfile/matchers),
[Caddy global logging](https://caddyserver.com/docs/caddyfile/options#log),
[Caddy trusted proxy 처리](https://caddyserver.com/docs/caddyfile/options#trusted-proxies),
[Caddy filter limitations](https://caddyserver.com/docs/caddyfile/directives/log#filter).
