#!/usr/bin/env bash
# Swift Registry — 프로덕션 스모크 테스트 (#115).
#
# 배포 직후 "정말로 서비스가 되는가"를 외부에서 확인한다. 컨테이너 healthcheck 는 프로세스가
# 살아 있는지만 보고, TLS·DNS·프록시 라우팅·호스트 게이팅은 보지 못한다.
#
#   ./scripts/smoke-prod.sh                    # .env.prod.example 기본 호스트로
#   PUBLIC_HOST=... APP_HOST=... REGISTRY_HOST=... ./scripts/smoke-prod.sh
#
# 종료 코드: 0 = 전 항목 통과, 1 = 하나라도 실패.

set -euo pipefail

PUBLIC_HOST="${PUBLIC_HOST:-swiftregistry.io}"
APP_HOST="${APP_HOST:-app.swiftregistry.io}"
REGISTRY_HOST="${REGISTRY_HOST:-registry.swiftregistry.io}"
REDIRECT_HOSTS="${REDIRECT_HOSTS:-www.${PUBLIC_HOST} swiftregistry.net www.swiftregistry.net}"
# 인증서 잔여 유효기간 최소 일수. 이보다 짧으면 갱신이 동작하지 않는다는 신호다.
MIN_CERT_DAYS="${MIN_CERT_DAYS:-30}"
CURL_TIMEOUT="${CURL_TIMEOUT:-15}"

pass=0
fail=0

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass + 1)); }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail + 1)); }
head_() { printf '\n\033[1m%s\033[0m\n' "$1"; }

# HTTP 상태 코드만 뽑는다. 리다이렉트는 따라가지 않는다(301 자체를 검증해야 하므로).
status_of() {
	curl -sS -o /dev/null -w '%{http_code}' --max-time "$CURL_TIMEOUT" "$1" 2>/dev/null || echo "000"
}

expect_status() {
	local url="$1" want="$2" label="$3" got
	got="$(status_of "$url")"
	if [ "$got" = "$want" ]; then
		ok "$label ($got)"
	else
		bad "$label — 기대 $want, 실제 $got : $url"
	fi
}

head_ "1. 세 호스트가 응답하는가"
expect_status "https://${PUBLIC_HOST}/"        200 "공개 사이트"
expect_status "https://${APP_HOST}/"           200 "대시보드 호스트"
expect_status "https://${REGISTRY_HOST}/healthz" 200 "레지스트리 healthz"

head_ "2. 리다이렉트가 정본 호스트로 301 하는가"
for h in $REDIRECT_HOSTS; do
	code="$(status_of "https://${h}/")"
	loc="$(curl -sS -o /dev/null -w '%{redirect_url}' --max-time "$CURL_TIMEOUT" "https://${h}/" 2>/dev/null || echo "")"
	if [ "$code" = "301" ] && [ "${loc#https://${PUBLIC_HOST}}" != "$loc" ]; then
		ok "$h → $loc"
	else
		bad "$h — 기대 301→https://${PUBLIC_HOST}, 실제 $code→${loc:-없음}"
	fi
done

head_ "3. 대시보드 로그인 폼이 뜨는가"
# 단순 200 이 아니라 로그인 페이지가 실제로 렌더되는지 본다 — 호스트 게이팅이 잘못되면
# 200 대신 404 가, 앱이 죽으면 5xx 가 나온다.
login_url="https://${APP_HOST}/${NEXT_PUBLIC_DEFAULT_LOCALE:-ko}/login"
expect_status "$login_url" 200 "로그인 페이지"

head_ "4. 호스트 게이팅이 공개 호스트에서 앱 세그먼트를 막는가"
# 공개 호스트로 대시보드 경로를 요청하면 열려서는 안 된다(fail-closed → 404).
gated="$(status_of "https://${PUBLIC_HOST}/${NEXT_PUBLIC_DEFAULT_LOCALE:-ko}/dashboard")"
if [ "$gated" = "404" ]; then
	ok "공개 호스트의 /dashboard 차단 (404)"
elif [ "$gated" = "200" ]; then
	bad "🔴 공개 호스트에서 /dashboard 가 열렸다 — 호스트 게이팅이 꺼져 있다(ALLOW_SINGLE_HOST_DEV 확인)"
else
	bad "공개 호스트 /dashboard — 기대 404, 실제 $gated"
fi

head_ "5. 인증이 필요한 API 가 실제로 401 을 주는가"
# 200 이면 인증이 통째로 빠진 것이고, 000 이면 프록시가 죽은 것이다.
expect_status "https://${APP_HOST}/api/me" 401 "미인증 /api/me"

head_ "6. TLS 인증서 잔여 기간"
for h in "$PUBLIC_HOST" "$APP_HOST" "$REGISTRY_HOST"; do
	end="$(echo | openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null \
		| openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2 || echo "")"
	if [ -z "$end" ]; then
		bad "$h — 인증서를 읽지 못했다"
		continue
	fi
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
