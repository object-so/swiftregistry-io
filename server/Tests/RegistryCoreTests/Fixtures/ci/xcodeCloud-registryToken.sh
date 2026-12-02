#!/bin/sh
REGISTRY_URL='https://registry.example.com:8443/api'
export REGISTRY_URL
REGISTRY_SCOPE='acme'
export REGISTRY_SCOPE
REGISTRY_TENANT='my-org'
export REGISTRY_TENANT
SIGNING_CERTIFICATE_PATH='certs/signer.der'
export SIGNING_CERTIFICATE_PATH
SIGNING_KEY_PATH='certs/signer.key'
export SIGNING_KEY_PATH
set -eu
set +x
cd "$CI_PRIMARY_REPOSITORY_PATH"
test ! -e "$HOME/.netrc" && test ! -L "$HOME/.netrc" || { echo 'Existing .netrc; cannot configure Xcode Cloud' >&2; exit 1; }
registry_credentials=$(mktemp -d "$HOME/.swiftregistry.XXXXXXXX")
trap 'rm -rf -- "$registry_credentials"' EXIT
swift package-registry set --global --scope "$REGISTRY_SCOPE" "$REGISTRY_URL"
test -n "$SWIFTPM_REGISTRY_TOKEN"
umask 077
printf '%s' "$SWIFTPM_REGISTRY_TOKEN" | swiftregistry login --registry "$REGISTRY_URL" --token-stdin --netrc "$registry_credentials/netrc" --swiftpm-config "$HOME/.swiftpm/configuration/registries.json" > /dev/null
test ! -d "$HOME/.netrc"
ln "$registry_credentials/netrc" "$HOME/.netrc"
test -f "$SIGNING_CERTIFICATE_PATH"
test -r "$SIGNING_CERTIFICATE_PATH"
test -f "$SIGNING_KEY_PATH"
test -r "$SIGNING_KEY_PATH"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
