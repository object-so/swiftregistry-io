#!/usr/bin/env bash
# Offline regression for the production artifact smoke gate; no live network or credentials.
set -euo pipefail
umask 077
smoke_fixture=$(mktemp -d)
export smoke_fixture
SMOKE_OPENSSL_BINARY="$(command -v openssl)"
export SMOKE_OPENSSL_BINARY
cleanup() {
 rm -rf "$smoke_fixture"
 [[ ! -e "$smoke_fixture" && ! -L "$smoke_fixture" ]]
}
trap cleanup EXIT
repo_root=$(cd "$(dirname "$0")/.." && pwd)
cp "$repo_root/scripts/smoke-prod.sh" "$smoke_fixture/smoke.sh"
printf '#!/usr/bin/env bash\nshift\n"$@"\n' > "$smoke_fixture/timeout"
chmod +x "$smoke_fixture/timeout"
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -keyout "$smoke_fixture/key" -out "$smoke_fixture/all.crt" -subj /CN=FixtureAuthority -addext subjectAltName=DNS:p.example.invalid,DNS:a.example.invalid,DNS:r.example.invalid,DNS:artifact.example.invalid >/dev/null 2>&1
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -keyout "$smoke_fixture/wrong-key" -out "$smoke_fixture/wrong.crt" -subj /CN=FixtureAuthority -addext subjectAltName=DNS:p.example.invalid,DNS:a.example.invalid,DNS:r.example.invalid >/dev/null 2>&1
cat > "$smoke_fixture/mock.sh" <<'MOCK'
#!/bin/bash
set -euo pipefail
export PUBLIC_HOST=p.example.invalid APP_HOST=a.example.invalid REGISTRY_HOST=r.example.invalid ARTIFACT_HOST=artifact.example.invalid REDIRECT_HOSTS=alias.example.invalid S3_BUCKET_ARTIFACTS=swiftregistry-artifacts
export TIMEOUT_BIN="$smoke_fixture/timeout"
curl() {
 local url="" fmt="" out="" prev="" arg code=200 loc=""
 for arg in "$@"; do
  case "$prev" in -w) fmt="$arg";; -o) out="$arg";; esac
  case "$arg" in http://*|https://*) url="$arg";; esac
  prev="$arg"
 done
 printf '%s\n' "$url" >> "$smoke_fixture/calls"
 if [[ "$url" == *artifact.example.invalid* ]]; then
  if [[ "$CASE" == dns ]]; then return 6; fi
  case "$url" in */.smoke-private-download) code=403;; *) code=404;; esac
  if [[ "$CASE" == route ]]; then code=404; fi
 elif [[ "$url" == *alias.example.invalid* ]]; then code=301;loc=https://p.example.invalid/
 elif [[ "$url" == https://p.example.invalid/ ]]; then code=307;loc=https://p.example.invalid/ko
 elif [[ "$url" == *p.example.invalid/ko/dashboard ]]; then code=307;loc=https://a.example.invalid/ko/dashboard
 elif [[ "$url" == *r.example.invalid/api/* ]]; then code=404
 elif [[ "$url" == *a.example.invalid/api/* ]]; then code=401
 fi
 if [[ -n "$out" && "$out" != /dev/null ]]; then printf '<Error><Code>AccessDenied</Code></Error>' > "$out"; fi
 case "$fmt" in '%{http_code}') printf '%s' "$code";; '%{redirect_url}') printf '%s' "$loc";; esac
}
openssl() {
 if [[ "$1" == s_client ]]; then
  if [[ "$CASE" == cert && "$*" == *artifact.example.invalid* ]]; then cat "$smoke_fixture/wrong.crt"; else cat "$smoke_fixture/all.crt"; fi
 else "$SMOKE_OPENSSL_BINARY" "$@"; fi
}
export -f curl openssl
: > "$smoke_fixture/calls"
bash "$smoke_fixture/smoke.sh"

MOCK
if ! CASE=ok bash "$smoke_fixture/mock.sh" > "$smoke_fixture/ok.log" 2>&1; then
 cat "$smoke_fixture/ok.log" >&2; exit 1
fi
grep -q artifact.example.invalid "$smoke_fixture/calls"
for scenario in dns route cert; do
 if CASE="$scenario" bash "$smoke_fixture/mock.sh" > "$smoke_fixture/$scenario.log" 2>&1; then
  printf 'Artifact smoke missed %s failure\n' "$scenario" >&2; exit 1
 fi
done
printf 'Artifact smoke: healthy passes; DNS, routing and certificate failures rejected\n'
