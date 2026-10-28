#!/usr/bin/env bash
# Swift Registry — 프로덕션 스모크 테스트 (#115).
#
# 배포 직후 "정말로 서비스가 되는가"를 외부에서 확인한다. 컨테이너 healthcheck 는 프로세스가
# 살아 있는지만 보고, TLS·DNS·프록시 라우팅·호스트 게이팅은 보지 못한다.
#
#   ARTIFACT_HOST=<configured-host> ./scripts/smoke-prod.sh
#   PUBLIC_HOST=... APP_HOST=... REGISTRY_HOST=... ARTIFACT_HOST=... ./scripts/smoke-prod.sh
#
# 종료 코드: 0 = 전 항목 통과, 1 = 하나라도 실패.

set -euo pipefail

PUBLIC_HOST="${PUBLIC_HOST:-swiftregistry.io}"
APP_HOST="${APP_HOST:-app.swiftregistry.io}"
REGISTRY_HOST="${REGISTRY_HOST:-registry.swiftregistry.io}"
: "${ARTIFACT_HOST:?ARTIFACT_HOST 필요 — 배포된 비공개 다운로드 호스트}"
S3_BUCKET_ARTIFACTS="${S3_BUCKET_ARTIFACTS:-swiftregistry-artifacts}"
case "$ARTIFACT_HOST" in
	*[!A-Za-z0-9.-]*) printf 'ARTIFACT_HOST에는 hostname만 지정해야 합니다\n' >&2; exit 1 ;;
esac
case "$S3_BUCKET_ARTIFACTS" in
	*[!a-z0-9.-]*) printf 'S3_BUCKET_ARTIFACTS must be a bucket name\n' >&2; exit 1 ;;
esac
REDIRECT_HOSTS="${REDIRECT_HOSTS:-www.${PUBLIC_HOST} swiftregistry.net www.swiftregistry.net}"
# 인증서 잔여 유효기간 최소 일수. 이보다 짧으면 갱신이 동작하지 않는다는 신호다.
MIN_CERT_DAYS="${MIN_CERT_DAYS:-30}"
CURL_TIMEOUT="${CURL_TIMEOUT:-15}"

# 🔴 **staging CA 로 배포하면 모든 HTTP 검사가 TLS 에서 먼저 죽는다.** `.env.prod.example` 이
# 안내하는 staging-우선 절차를 따르면 Caddy 는 Let's Encrypt **staging** 인증서를 서빙하는데,
# curl 은 기본 신뢰 저장소를 쓰므로 60(cert verify failed)으로 실패한다 — TLS 항목만이 아니라
# 200/301/401 검사가 전부 무의미해져 staging 단계의 스모크가 아무것도 검증하지 못한다.
#
# `ALLOW_STAGING_CERT=1` 이면 검증을 우회한다. `deploy-prod.sh smoke` 가 환경 파일의 `ACME_CA`
# 에서 staging 여부를 읽어 자동으로 켠다.
#
# 🔴 그런데 우회를 켜는 순간 **"정식 CA 로 전환했는데 실패해서 아직 staging 인증서를 서빙 중"**
# 인 상태도 조용히 통과한다. 그래서 아래 5번에서 **발급자(issuer)를 직접 확인**해,
# 이 플래그 없이 staging 인증서를 만나면 실패시키고, 플래그가 있으면 명시적으로 보고한다.
# 🔴 **정확히 `1` 만 수용한다.** "비어 있지 않으면 통과"로 두면 `ALLOW_STAGING_CERT=0` 이나
# `false` 처럼 **거부하려고 쓴 값이 우회를 켜고**, 아래 발급자 검사까지 staging 인증서를
# "의도적 허용"으로 통과시킨다. `deploy-prod.sh` 의 `ACK_SHARED_DOCKER_DAEMON` 과 같은 계열이라
# 함께 맞춘다(한쪽만 고치면 다른 쪽이 같은 방식으로 뚫린다).
ALLOW_STAGING_CERT="${ALLOW_STAGING_CERT:-}"
if [ -n "$ALLOW_STAGING_CERT" ] && [ "$ALLOW_STAGING_CERT" != "1" ]; then
	printf '  \033[33m!\033[0m ALLOW_STAGING_CERT=%s 는 무시한다(정확히 "1" 만 우회를 켠다)\n' "$ALLOW_STAGING_CERT"
	ALLOW_STAGING_CERT=""
fi
curl_opts=(-sS --max-time "$CURL_TIMEOUT")
if [ "$ALLOW_STAGING_CERT" = "1" ]; then
	curl_opts+=(-k)
fi

# 🔴 `openssl s_client` 에는 범용 연결 타임아웃 옵션이 없다(`-timeout` 은 DTLS 전용). 443 이
# 블랙홀이면 커널 connect 타임아웃(대개 2분 이상)까지 그대로 매달려, 배포 직후 방화벽 설정이
# 틀렸을 때 스모크가 **끝나지 않는다**. 외부 `timeout` 으로 감싼다.
#   - Linux: coreutils `timeout`
#   - macOS: coreutils 설치 시 `gtimeout`
# 둘 다 없으면 한 번만 경고하고 타임아웃 없이 진행한다(검사 자체를 건너뛰지는 않는다).
# 🔴 호출자가 `TIMEOUT_BIN` 을 주입하면 그것을 우선한다. `deploy-prod.sh smoke` 는 `env -i` 로
# 고정 PATH 를 주는데, Apple Silicon macOS 의 `gtimeout` 은 `/opt/homebrew/bin` 에 있어 그 PATH 에
# 없다 — 그러면 여기서 탐지에 실패해 **`openssl s_client` 가 무제한 대기 폴백으로 떨어지고**,
# 타임아웃 방어가 조용히 사라진다(환경 격리를 강화하다 다른 방어를 깬 사례).
# 그래서 래퍼가 `env -i` **이전에** 절대경로로 찾아 넘겨준다.
TIMEOUT_BIN="${TIMEOUT_BIN:-$(command -v timeout || command -v gtimeout || true)}"
# 🔴 **없으면 여기서 한 번, 눈에 보이게 알린다.** 이 경고를 `with_timeout` 안에서 내면 호출부의
# `pem="$(... 2>/dev/null)"` 이 통째로 삼켜서, 443 이 블랙홀일 때 "왜 멈췄는지" 알려줄 유일한
# 단서가 사라진다 — 경고를 stdout 에서 stderr 로 옮겨 고쳤던 결함이 다른 층에서 되살아난다.
# 시작 시점이면 어떤 호출부의 리디렉션도 이 출력에 닿지 못한다.
if [ -z "$TIMEOUT_BIN" ]; then
	printf '  \033[33m!\033[0m timeout/gtimeout 없음 — TLS 검사에 타임아웃을 걸 수 없다. 443 이 블랙홀이면 커널 연결 타임아웃까지 멈춘 것처럼 보인다(macOS: brew install coreutils)\n' >&2
fi
with_timeout() {
	if [ -n "$TIMEOUT_BIN" ]; then
		"$TIMEOUT_BIN" "$@"
	else
		# 경고는 **스크립트 시작 시점**에 이미 냈다(아래 pre-flight). 여기서 내면 호출부의
		# `2>/dev/null` 이 그대로 삼켜, 경고를 stderr 로 옮긴 의미까지 사라진다.
		shift # 초 인자를 버린다
		"$@"
	fi
}

pass=0
fail=0

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass + 1)); }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail + 1)); }
head_() { printf '\n\033[1m%s\033[0m\n' "$1"; }

# HTTP 상태 코드만 뽑는다. 리다이렉트는 따라가지 않는다(301 자체를 검증해야 하므로).
status_of() {
	curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || echo "000"
}

expect_status() {
	local url="$1" want="$2" label="$3" got
	# 넷째 인자가 있으면 그 메서드로 빈 JSON 본문을 보낸다(GET 을 받지 않는 경로용).
	if [ -n "${4:-}" ]; then
		got="$(curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' -X "$4" -H 'Content-Type: application/json' -d '{}' "$url" 2>/dev/null || echo "000")"
	else
		got="$(status_of "$url")"
	fi
	if [ "$got" = "$want" ]; then
		ok "$label ($got)"
	else
		bad "$label — 기대 $want, 실제 $got : $url"
	fi
}

LOCALE="${NEXT_PUBLIC_DEFAULT_LOCALE:-ko}"

head_ "1. 세 호스트가 응답하는가"
# 🔴 로케일 없는 경로(`/` 포함)는 middleware가 `/{locale}`로 307 정규화한다. `status_of`는
# 리다이렉트를 따라가지 않으므로(301 자체를 검증해야 하므로) 루트를 200으로 기대하면
# **정상 배포에서 실패**한다. 로케일 붙은 경로를 직접 찌르고, 정규화 리다이렉트는 따로 확인한다.
expect_status "https://${PUBLIC_HOST}/${LOCALE}"   200 "공개 사이트(로케일 경로)"
expect_status "https://${APP_HOST}/${LOCALE}/login" 200 "대시보드 호스트(로그인 페이지)"
# 🔴 `/healthz`(liveness)가 아니라 `/readyz`(readiness)를 본다. `/healthz`는 프로세스가 살아
# 있으면 DB·Redis·MinIO가 전부 죽어 있어도 200을 준다 — 그러면 이 스모크가 통과하는데도
# 발행·다운로드·인증 동작이 전부 불가능한 상태를 놓친다. `/readyz`가 실제 의존성을 점검한다.
expect_status "https://${REGISTRY_HOST}/readyz"    200 "레지스트리 readyz(DB·Redis·S3 점검)"

head_ "1-a. 비공개 아티팩트 호스트의 외부 라우팅"
artifact_body="$(mktemp)"
trap 'rm -f "$artifact_body"' EXIT
artifact_code="$(curl "${curl_opts[@]}" -o "$artifact_body" -w '%{http_code}' "https://${ARTIFACT_HOST}/${S3_BUCKET_ARTIFACTS}/.smoke-private-download" 2>/dev/null || echo "000")"
if [ "$artifact_code" = "403" ] && grep -q '<Code>AccessDenied</Code>' "$artifact_body"; then
	ok "아티팩트 HTTPS 객체 경로가 S3 인증 거부에 도달함"
else
	bad "아티팩트 HTTPS 라우팅 — 기대 S3 AccessDenied403, 실제 $artifact_code"
fi
expect_status "https://${ARTIFACT_HOST}/api/auth/me" 404 "아티팩트 호스트에서 관리 API 차단"
expect_status "https://${ARTIFACT_HOST}/${S3_BUCKET_ARTIFACTS}/" 404 "아티팩트 호스트에서 bucket listing 차단"

head_ "1-b. 로케일 정규화 리다이렉트"
root_code="$(status_of "https://${PUBLIC_HOST}/")"
# 🔴 **Location 을 실제로 확인한다.** 상태 코드만 3xx 인지 보고 "→ /${LOCALE} 정규화"라고
# 보고하면, 기본 로케일이 `en` 으로 배포됐는데 미들웨어가 여전히 `/ko` 로 보내는(또는 아예 다른
# 호스트로 튕기는) 상태에서도 통과한다 — 검사 이름이 검사 내용과 어긋나는 거짓 안심이다.
root_loc="$(curl "${curl_opts[@]}" -o /dev/null -w '%{redirect_url}' "https://${PUBLIC_HOST}/" 2>/dev/null || echo "")"
if [ "$root_code" = "307" ] || [ "$root_code" = "308" ] || [ "$root_code" = "302" ]; then
	case "$root_loc" in
		# 🔴 **하위 경로를 받으면 안 된다.** 이 검사는 "루트가 `/{locale}` 로 정규화되는가"인데
		# `/${LOCALE}/`* 를 허용하면 `/ko/dashboard`·`/ko/error` 로 튕겨도 "정규화 성공"으로
		# 보고한다 — 홈페이지가 더는 홈페이지가 아닌데 검사는 초록이다. 정확히 `/{locale}` 과
		# 후행 슬래시 형태만 받는다. (별칭 리다이렉트 검사는 `{uri}` 를 보존하므로 하위 경로가
		# 정상이다 — 그쪽과 규칙이 다른 이유다.)
		"https://${PUBLIC_HOST}/${LOCALE}" | "https://${PUBLIC_HOST}/${LOCALE}/")
			ok "루트 → /${LOCALE} 정규화 ($root_code → $root_loc)"
			;;
		*)
			bad "루트 리다이렉트 대상이 /${LOCALE} 가 아니다 — $root_code → ${root_loc:-없음} (NEXT_PUBLIC_DEFAULT_LOCALE 와 web 빌드의 기본 로케일이 어긋났는지 확인할 것)"
			;;
	esac
elif [ "$root_code" = "200" ]; then
	ok "루트가 직접 200 (미들웨어 정규화 없음 — 구성에 따라 정상)"
else
	bad "루트 — 기대 200 또는 3xx, 실제 $root_code"
fi

head_ "2. 리다이렉트가 정본 호스트로 301 하는가"
for h in $REDIRECT_HOSTS; do
	code="$(status_of "https://${h}/")"
	loc="$(curl "${curl_opts[@]}" -o /dev/null -w '%{redirect_url}' "https://${h}/" 2>/dev/null || echo "")"
	# 🔴 **접두사 제거 비교를 쓰지 않는다.** `${loc#https://$PUBLIC_HOST}` 방식은
	# `https://swiftregistry.io.attacker.example/` 처럼 **기대 문자열로 시작하기만 하면** 통과한다
	# — 리다이렉트 탈취를 검사가 승인해 주는 꼴이다. 호스트 경계까지 포함해 정확히 매칭한다.
	case "$loc" in
		"https://${PUBLIC_HOST}" | "https://${PUBLIC_HOST}/"* | "https://${PUBLIC_HOST}?"*)
			host_ok=1 ;;
		*) host_ok=0 ;;
	esac
	if [ "$code" = "301" ] && [ "$host_ok" = "1" ]; then
		ok "$h → $loc"
	else
		bad "$h — 기대 301→https://${PUBLIC_HOST}, 실제 $code→${loc:-없음}"
	fi
done

head_ "2-b. http 진입점이 결국 정본 HTTPS 에 도달하는가"
# 🔴 별칭 블록에 `http://` 리스너가 없어 Caddy 자동 HTTPS 가 **308**로 먼저 답하고, 그 뒤의
# HTTPS 요청이 301 을 받는다(Caddyfile 주석 참고). HTTPS 만 검사하면 이 진입점이 통째로
# 미검증으로 남으므로, 여기서는 **리다이렉트를 따라가(-L) 최종 도착지**를 확인한다.
for h in $REDIRECT_HOSTS; do
	# 🔴 **첫 응답이 곧 301이어야 한다.** 최종 도착지만 보면 Caddyfile 의 명시 `http://` 블록이
	# 사라지거나 일부 별칭을 누락해도 자동 HTTPS 의 308 → HTTPS 별칭의 301 경로로 결국 정본에
	# 닿아 **통과한다** — 즉 규약 위반을 검사가 승인한다. 첫 홉의 코드와 Location 을 직접 본다.
	first_code="$(curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' "http://${h}/" 2>/dev/null || echo "000")"
	first_loc="$(curl "${curl_opts[@]}" -o /dev/null -w '%{redirect_url}' "http://${h}/" 2>/dev/null || echo "")"
	case "$first_loc" in
		"https://${PUBLIC_HOST}" | "https://${PUBLIC_HOST}/"* | "https://${PUBLIC_HOST}?"*) loc_ok=1 ;;
		*) loc_ok=0 ;;
	esac
	if [ "$first_code" = "301" ] && [ "$loc_ok" = "1" ]; then
		ok "http://$h → 301 → $first_loc"
	elif [ "$first_code" = "308" ]; then
		bad "http://$h — **308**(자동 HTTPS 업그레이드)이 먼저 나온다. Caddyfile 의 http 별칭 블록이 이 호스트를 덮지 못한다(REDIRECT_HOSTS_HTTP 파생 확인)"
	else
		bad "http://$h — 기대 301→https://${PUBLIC_HOST}, 실제 $first_code→${first_loc:-없음}"
	fi
done

head_ "3. 호스트 분리가 동작하는가"
# 🔴 레지스트리 호스트에서 **관리 API 가 차단**되는지 확인한다. `TokenController`·`AuthController`·
# `OrgController` 는 앱 루트에 등록돼 있어(Routes.swift) Caddy 가 api:8080 을 무조건 프록시하면
# 레지스트리 호스트로도 도달한다 — 세션·CSRF·CORS 정책이 app 호스트를 전제로 설계돼 있으므로
# 호스트 분리 자체가 방어선이다. Caddyfile 의 `@management path /api/*` → 404 를 검증한다.
expect_status "https://${REGISTRY_HOST}/api/auth/me" 404 "레지스트리 호스트에서 관리 API 차단"
# 이 경로는 POST 만 받는다. GET 으로 보면 Caddy 가 차단하지 않아도 API 가 404 를 주므로 차단을 확인하지 못한다
# (v0.12.0 배포에서 차단이 빠졌는데도 이 항목이 통과했다). 같은 POST 가 app 호스트에서는 401 이어야
# «레지스트리 호스트의 404» 가 Caddy 의 차단임을 알 수 있다.
expect_status "https://${REGISTRY_HOST}/api/integrations/snippets" 404 "레지스트리 호스트에서 통합 API 차단" POST
expect_status "https://${APP_HOST}/api/integrations/snippets" 401 "app 호스트의 통합 API 는 살아 있음(미인증 401)" POST
# 같은 경로가 app 호스트에서는 살아 있어야 한다(아래 4번이 401 로 확인).
# 🔴 `APP_HOST`가 설정된 정상 배포에서 공개 호스트의 앱 세그먼트 요청은 **404가 아니라 app
# 호스트로의 307 리다이렉트**다(web/middleware.ts, web/middleware.test.ts가 명시 검증).
# 404는 `APP_HOST` 자체가 없을 때의 fail-closed 동작이므로, 404를 기대하면 정상 배포에서
# 거짓 보안 경보가 뜬다. 여기서는 307과 Location의 호스트를 검증한다.
dash_path="/${LOCALE}/dashboard"
dash_code="$(status_of "https://${PUBLIC_HOST}${dash_path}")"
dash_loc="$(curl "${curl_opts[@]}" -o /dev/null -w '%{redirect_url}' "https://${PUBLIC_HOST}${dash_path}" 2>/dev/null || echo "")"
case "$dash_code" in
	307 | 308 | 302)
		# 위와 같은 이유로 정확 매칭한다(접두사 비교는 `app.swiftregistry.io.evil.example` 을 통과시킨다).
		case "$dash_loc" in
			"https://${APP_HOST}" | "https://${APP_HOST}/"* | "https://${APP_HOST}?"*)
				ok "공개 호스트 ${dash_path} → app 호스트로 $dash_code" ;;
			*)
				bad "리다이렉트 대상이 app 호스트가 아니다 — ${dash_loc:-없음}" ;;
		esac
		;;
	404)
		bad "🔴 404 — APP_HOST 미설정으로 fail-closed 상태다(빌드 인자 NEXT_PUBLIC_APP_BASE_URL 확인)"
		;;
	200)
		bad "🔴 공개 호스트에서 대시보드가 그대로 열렸다 — 호스트 분리가 꺼져 있다(ALLOW_SINGLE_HOST_DEV 확인)"
		;;
	*) bad "공개 호스트 ${dash_path} — 기대 3xx, 실제 $dash_code" ;;
esac

head_ "4. 인증이 필요한 API 가 실제로 401 을 주는가"
# 🔴 세션 조회 라우트는 `AuthController.boot`가 `/api/auth/me`로 등록한다(`/api/me`는 없다).
# 잘못된 경로를 찌르면 정상 배포에서도 404가 나와 스크립트가 항상 실패한다.
# 200이면 인증이 통째로 빠진 것이고, 000이면 프록시가 죽은 것이다.
expect_status "https://${APP_HOST}/api/auth/me" 401 "미인증 /api/auth/me"

head_ "5. TLS 인증서 — 발급자 + 잔여 기간"
for h in "$PUBLIC_HOST" "$APP_HOST" "$REGISTRY_HOST" "$ARTIFACT_HOST"; do
	# 인증서를 한 번만 받아 발급자와 만료일을 함께 본다(핸드셰이크 2회 방지).
	pem="$(echo | with_timeout "$CURL_TIMEOUT" openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null || echo "")"
	end="$(printf '%s' "$pem" | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2 || echo "")"
	issuer="$(printf '%s' "$pem" | openssl x509 -noout -issuer 2>/dev/null || echo "")"
	# 🔴 **`-k` 는 호스트명 검증까지 끈다.** staging 인증서를 허용하려고 `-k` 를 켜면 curl 은
	# 서명 신뢰뿐 아니라 **인증서가 그 호스트명을 담고 있는지도 확인하지 않는다**. 아래 발급자·
	# 만료 검사는 그 둘만 보므로, Caddy 가 엉뚱한 사이트 블록의 인증서를 서빙해도(호스트 오타·
	# 사이트 주소 누락) 스모크가 전부 초록이다 — 정식 전환 후에야 브라우저가 잡는다.
	# 그래서 SAN(없으면 CN)에 이 호스트가 실제로 있는지 **직접 대조**한다.
	# 🔴 **`-ext subjectAltName` 출력은 헤딩 줄로 시작한다** — 실측:
	#     X509v3 Subject Alternative Name:
	#         DNS:p.example, DNS:www.p.example
	# 그래서 출력 전체를 콤마로 감싸 부분 문자열로 찾으면 **첫 항목 앞에 콤마가 없어**
	# 단일 SAN 은 물론 복수 SAN 의 첫 항목까지 못 찾는다(둘 다 실패함을 인증서로 확인했다).
	# 항목을 줄 단위로 **추출해서** 정확히 대조한다.
	san_hosts="$(printf '%s' "$pem" | openssl x509 -noout -ext subjectAltName 2>/dev/null \
		| tr ',' '\n' | sed -n 's/^[[:space:]]*DNS:[[:space:]]*//p' | tr -d ' ' || true)"
	if [ -z "$san_hosts" ]; then
		# SAN 이 없는 인증서는 CN 으로 폴백한다(현대 브라우저는 CN 을 보지 않지만, 여기서는
		# "무엇을 서빙 중인가"를 알려주는 진단 가치가 있다).
		san_hosts="$(printf '%s' "$pem" | openssl x509 -noout -subject 2>/dev/null \
			| sed -n 's/.*CN[[:space:]]*=[[:space:]]*\([^,/]*\).*/\1/p' | tr -d ' ' || true)"
	fi
	host_in_cert=0
	printf '%s\n' "$san_hosts" | grep -qxF "$h" && host_in_cert=1
	# 와일드카드 인증서: `*.example.com` 은 `a.example.com` 만 덮고 `example.com` 은 못 덮는다.
	if [ "$host_in_cert" = "0" ]; then
		case "$h" in
			*.*) printf '%s\n' "$san_hosts" | grep -qxF "*.${h#*.}" && host_in_cert=1 ;;
		esac
	fi
	san="$(printf '%s' "$san_hosts" | tr '\n' ' ')"
	if [ "$host_in_cert" = "1" ]; then
		ok "$h 인증서에 호스트명 포함"
	else
		bad "$h 인증서에 이 호스트명이 없다 — Caddy 가 다른 사이트 블록의 인증서를 서빙 중일 수 있다(사이트 주소 오타·누락 확인). SAN=${san:-읽기 실패}"
	fi
	if [ -z "$end" ]; then
		bad "$h — 인증서를 읽지 못했다(${CURL_TIMEOUT}s 타임아웃 또는 핸드셰이크 실패)"
		continue
	fi

	# 🔴 **발급자를 확인한다.** staging 인증서를 허용하려고 `-k` 를 켠 상태에서는, 정식 CA 로
	# 전환했는데 발급이 실패해 **여전히 staging 인증서를 서빙 중**인 상태가 조용히 통과한다.
	# 브라우저 사용자에게는 경고 화면이 뜨는데 스모크는 green 인, 최악의 조합이다.
	# Let's Encrypt staging 의 발급자에는 "STAGING"/"Fake" 문자열이 들어간다.
	case "$issuer" in
		*STAGING* | *staging* | *Fake* | *FAKE*)
			if [ -n "$ALLOW_STAGING_CERT" ]; then
				ok "$h — staging 인증서 (ALLOW_STAGING_CERT 로 의도적 허용, 브라우저는 신뢰하지 않는다)"
			else
				bad "🔴 $h — **staging 인증서를 서빙 중이다**. 정식 CA 로 전환했다면 발급이 실패한 것이다(logs caddy 확인). 검증 단계라면 ALLOW_STAGING_CERT=1 로 실행할 것"
			fi
			;;
		"")
			bad "$h — 발급자를 읽지 못했다"
			;;
		*)
			if [ -n "$ALLOW_STAGING_CERT" ]; then
				ok "$h — 정식 인증서 (ALLOW_STAGING_CERT 가 켜져 있으나 불필요하다 — 끄고 다시 돌릴 것)"
			fi
			;;
	esac
	# macOS(BSD date)와 GNU date 양쪽을 지원한다.
	if end_ts="$(date -d "$end" +%s 2>/dev/null)"; then :
	elif end_ts="$(date -j -f '%b %d %T %Y %Z' "$end" +%s 2>/dev/null)"; then :
	else
		bad "$h — 만료일 파싱 실패($end)"
		continue
	fi
	days=$(( (end_ts - $(date +%s)) / 86400 ))
	if [ "$days" -ge "$MIN_CERT_DAYS" ]; then
		ok "$h — ${days}일 남음"
	else
		bad "$h — ${days}일 남음(최소 ${MIN_CERT_DAYS}일). 갱신이 동작하지 않는지 확인할 것"
	fi
done

printf '\n\033[1m결과: 통과 %d · 실패 %d\033[0m\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
