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
XCODE_PROJECT_PATH='Packages/App'
export XCODE_PROJECT_PATH
set -eu
set +x
cd "$CI_PRIMARY_REPOSITORY_PATH"
cd "$XCODE_PROJECT_PATH"
swift package-registry set --global --scope "$REGISTRY_SCOPE" "$REGISTRY_URL"
test -n "$SWIFTPM_REGISTRY_TOKEN"
umask 077
printf '%s' "$SWIFTPM_REGISTRY_TOKEN" | swiftregistry login --registry "$REGISTRY_URL" --token-stdin > /dev/null
test -f "$SIGNING_CERTIFICATE_PATH"
test -r "$SIGNING_CERTIFICATE_PATH"
test -f "$SIGNING_KEY_PATH"
test -r "$SIGNING_KEY_PATH"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
