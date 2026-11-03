#!/usr/bin/env bash
# User-run only. Requires a previously built binary, Docker Compose, curl, openssl, python3.
# Uses fixed loopback ports 18080/18443/15439; refuses occupied API ports.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
root="$PWD"
binary="${SSO_PROOF_BINARY:-$root/server/.build/debug/swiftregistry}"
[[ -x "$binary" ]] || { echo 'Build swiftregistry first, or set SSO_PROOF_BINARY.' >&2; exit 1; }
for command in docker curl openssl python3; do command -v "$command" >/dev/null; done
python3 - <<'PY'
import socket
for port in (18080, 18443, 15439):
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', port))
PY
run_dir="$(mktemp -d "${TMPDIR:-/tmp}/swiftregistry-sso.XXXXXXXX")"
project="sso-proof-$(date +%s)-$$"
export SSO_PROOF_TLS_DIR="$run_dir/tls"
mkdir "$SSO_PROOF_TLS_DIR"
compose=(docker compose --project-name "$project" -f "$root/infra/sso/keycloak-compose.yml")
api_pid=''
new_image_refs=()
for image_ref in quay.io/keycloak/keycloak:26.0.8 postgres:16.6-alpine; do
  if ! docker image inspect "$image_ref" >/dev/null 2>&1; then new_image_refs+=("$image_ref"); fi
done
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  # 실패 원인 진단용: 경고 이상 API 로그만 남긴다(요청 본문·쿠키는 로그에 없다).
  if [[ $status -ne 0 && -f "$run_dir/api.log" ]]; then grep -E ' (warning|error|critical) ' "$run_dir/api.log" | tail -20 >&2 || true; fi
  if [[ -n "$api_pid" ]]; then kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; fi
  if ! "${compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1; then
    echo "Cleanup failed for project $project. Evidence retained at $run_dir." >&2; exit 1
  fi
  if [[ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" || -n "$(docker network ls -q --filter "label=com.docker.compose.project=$project")" || -n "$(docker volume ls -q --filter "label=com.docker.compose.project=$project")" ]]; then
    echo "Resources remain for $project. Evidence retained at $run_dir." >&2; exit 1
  fi
  # Remove only images absent before this run; never force removal or prune shared caches.
  for image_ref in "${new_image_refs[@]}"; do
    if docker image inspect "$image_ref" >/dev/null 2>&1; then
      if ! docker image rm "$image_ref" >/dev/null 2>&1; then
        echo "Image cleanup failed for $image_ref (possibly now shared). Evidence retained at $run_dir." >&2; exit 1
      fi
      if docker image inspect "$image_ref" >/dev/null 2>&1; then
        echo "Image remains: $image_ref. Evidence retained at $run_dir." >&2; exit 1
      fi
    fi
  done
  rm -rf -- "$run_dir"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# New temporary local fixture keys only; no existing key/certificate is read.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1 -addext 'subjectAltName=IP:127.0.0.1,DNS:localhost' -keyout "$SSO_PROOF_TLS_DIR/key.pem" -out "$SSO_PROOF_TLS_DIR/cert.pem" >/dev/null 2>&1
# Keycloak's container user needs read access only to these disposable fixtures.
chmod 755 "$run_dir" "$SSO_PROOF_TLS_DIR"
chmod 644 "$SSO_PROOF_TLS_DIR/key.pem" "$SSO_PROOF_TLS_DIR/cert.pem"
"${compose[@]}" up -d >/dev/null
issuer='https://127.0.0.1:18443/realms/swiftregistry-proof'
api='http://127.0.0.1:18080'
wait_http() {
  local attempt
  for attempt in {1..60}; do
    if curl --silent --fail --max-time 2 --cacert "$SSO_PROOF_TLS_DIR/cert.pem" "$1" >/dev/null; then return; fi
    sleep 1
  done
  echo 'Local service did not become ready.' >&2; return 1
}
wait_http "$issuer/.well-known/openid-configuration"
for attempt in {1..60}; do
  if "${compose[@]}" exec -T postgres pg_isready -U sso_proof -d sso_proof >/dev/null 2>&1; then break; fi
  sleep 1
done
export DATABASE_URL='postgres://sso_proof:local-proof-only@127.0.0.1:15439/sso_proof?sslmode=disable'
export TOKEN_HASH_PEPPER="$(openssl rand -hex 32)"
export HTTP_HOST=127.0.0.1 HTTP_PORT=18080 APP_ORIGIN="$api" REGISTRY_BASE_URL="$api"
export SSO_IDP_AUTHORITIES='127.0.0.1:18443' SSO_LOCAL_CA_CERTIFICATE="$SSO_PROOF_TLS_DIR/cert.pem"
export SIGNUP_ENABLED=true
# 호출한 셸과 저장소 .env의 Redis 설정을 쓰지 않는다(빈 값은 미설정으로 취급되고 dotenv가 덮어쓰지 않는다).
export REDIS_URL=''
"$binary" migrate --env development >"$run_dir/migrate.log" 2>&1
start_api() { "$binary" serve --env development >"$run_dir/api.log" 2>&1 & api_pid=$!; wait_http "$api/healthz"; }
start_api
cookies="$run_dir/cookies"
csrf() { curl --silent --show-error --fail -c "$cookies" -b "$cookies" "$api/api/auth/csrf" | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])'; }
mutate() {
  local token
  token="$(csrf)"
  curl --silent --show-error --fail -c "$cookies" -b "$cookies" -H 'Content-Type: application/json' -H "X-CSRF-Token: $token" -X "$1" --data-binary @- "$api$2"
}
printf '%s' '{"email":"proof-owner@example.com","password":"local-owner-password-2026","name":"Proof owner"}' | mutate POST /api/auth/signup >/dev/null
printf '%s' '{"email":"proof-owner@example.com","password":"local-owner-password-2026"}' | mutate POST /api/auth/login >/dev/null
org_id="$(printf '%s' '{"name":"Proof","slug":"sso-proof"}' | mutate POST /api/orgs | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
# Target only the new disposable DB belonging to this Compose project.
"${compose[@]}" exec -T postgres psql -v ON_ERROR_STOP=1 -U sso_proof -d sso_proof >/dev/null <<'SQL'
INSERT INTO organization_subscriptions (id, organization_id, tier, status, customer_key, current_period_start, current_period_end)
SELECT '00000000-0000-0000-0000-000000000006', id, 'enterprise', 'active', 'local-proof-customer-key-0001', now(), now() + interval '1 day' FROM organizations WHERE slug = 'sso-proof';
SQL
printf '{"protocol":"oidc","enabled":true,"enforced":false,"issuer":"%s","client_id":"swiftregistry-oidc","client_secret":"local-proof-client-secret","discovery_url":"%s/.well-known/openid-configuration","allowed_domains":["example.com"]}' "$issuer" "$issuer" | mutate PUT "/api/orgs/$org_id/sso" >"$run_dir/config.json"
# Demonstrate JIT despite signup lockdown; discard the owner's browser session.
kill "$api_pid"; wait "$api_pid" || true; api_pid=''
export SIGNUP_ENABLED=false
start_api
rm -f "$cookies"
curl --silent --show-error --fail -D "$run_dir/start.headers" -c "$cookies" "$api/api/sso/sso-proof/start" >/dev/null
location_header() { python3 -c 'import sys; from pathlib import Path; lines=Path(sys.argv[1]).read_text().splitlines(); print(next(x.split(":",1)[1].strip() for x in reversed(lines) if x.lower().startswith("location:")))' "$1"; }
authorize="$(location_header "$run_dir/start.headers")"
curl --silent --show-error --fail --location --cacert "$SSO_PROOF_TLS_DIR/cert.pem" -c "$cookies" -b "$cookies" "$authorize" >"$run_dir/login.html"
action="$(python3 - "$run_dir/login.html" <<'PY'
from html.parser import HTMLParser
from pathlib import Path
import sys
class Form(HTMLParser):
    action = None
    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == 'form' and attrs.get('id') == 'kc-form-login': self.action = attrs['action']
p = Form(); p.feed(Path(sys.argv[1]).read_text()); assert p.action; print(p.action)
PY
)"
# Fixture credentials only; do not enable shell tracing.
curl --silent --show-error --fail --cacert "$SSO_PROOF_TLS_DIR/cert.pem" -c "$cookies" -b "$cookies" -D "$run_dir/login.headers" --data-urlencode username=proof-user --data-urlencode password=local-proof-user-password --data-urlencode credentialId= "$action" >/dev/null
callback="$(location_header "$run_dir/login.headers")"
[[ "$callback" == "$api/api/sso/callback?"* ]] || { echo 'Unexpected callback origin/path.' >&2; exit 1; }
curl --silent --show-error --fail -c "$cookies" -b "$cookies" -D "$run_dir/callback.headers" "$callback" >/dev/null
curl --silent --show-error --fail -b "$cookies" "$api/api/auth/me" >"$run_dir/me.json"
python3 - "$run_dir/me.json" <<'PY'
import json,sys
from pathlib import Path
me = json.loads(Path(sys.argv[1]).read_text())
assert me['user']['email'] == 'proof-user@example.com'
assert any(m['slug'] == 'sso-proof' and m['role'] == 'member' for m in me['memberships'])
print('OIDC authorization code + PKCE -> JIT member -> session cookie -> /api/auth/me: PASS')
PY
"${compose[@]}" exec -T postgres psql -At -v ON_ERROR_STOP=1 -U sso_proof -d sso_proof -c "SELECT count(*) FROM audit_events WHERE action = 'sso.jit.created'" | python3 -c 'import sys; assert sys.stdin.read().strip() == "1"; print("JIT audit: PASS")'
