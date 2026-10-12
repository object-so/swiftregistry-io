#!/bin/sh
REGISTRY_URL='https://registry.example.com'
export REGISTRY_URL
REGISTRY_AUTH_HOST='registry.example.com'
export REGISTRY_AUTH_HOST
set -eu
set +x
cd "$CI_PRIMARY_REPOSITORY_PATH"
trap 'rm -f "${netrc_file:-}"' EXIT
swift package-registry set --global "$REGISTRY_URL"
test -n "$SWIFTPM_NETRC_DATA"
umask 077
netrc_file=$(mktemp)
printf '%s\n' "$SWIFTPM_NETRC_DATA" > "$netrc_file"
chmod 600 "$netrc_file"
mv -f "$netrc_file" "$HOME/.netrc"
config="$HOME/.swiftpm/configuration/registries.json"
mkdir -p "$(dirname "$config")"
test -f "$config" || printf '%s\n' '{"authentication":{},"registries":{},"version":1}' > "$config"
jq --arg host "$REGISTRY_AUTH_HOST" '.authentication[$host] = {"type": "token"}' "$config" > "$config.tmp"
mv -f "$config.tmp" "$config"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
