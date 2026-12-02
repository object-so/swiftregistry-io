#!/bin/sh
REGISTRY_URL='https://registry.example.com'
export REGISTRY_URL
REGISTRY_AUTH_HOST='registry.example.com'
export REGISTRY_AUTH_HOST
set -eu
set +x
cd "$CI_PRIMARY_REPOSITORY_PATH"
test ! -e "$HOME/.netrc" && test ! -L "$HOME/.netrc" || { echo 'Existing .netrc; cannot configure Xcode Cloud' >&2; exit 1; }
registry_credentials=$(mktemp -d "$HOME/.swiftregistry.XXXXXXXX")
trap 'rm -rf -- "$registry_credentials"' EXIT
swift package-registry set --global "$REGISTRY_URL"
test -n "$SWIFTPM_NETRC_DATA"
umask 077
netrc_file="$registry_credentials/netrc.tmp"
printf '%s\n' "$SWIFTPM_NETRC_DATA" > "$netrc_file"
chmod 600 "$netrc_file"
mv -f "$netrc_file" "$registry_credentials/netrc"
config="$HOME/.swiftpm/configuration/registries.json"
mkdir -p "$(dirname "$config")"
test -f "$config" || printf '%s\n' '{"authentication":{},"registries":{},"version":1}' > "$config"
jq --arg host "$REGISTRY_AUTH_HOST" '.authentication[$host] = {"type": "token"}' "$config" > "$config.tmp"
mv -f "$config.tmp" "$config"
test ! -d "$HOME/.netrc"
ln "$registry_credentials/netrc" "$HOME/.netrc"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
