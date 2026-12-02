#!/usr/bin/env bash
set -eu
set +x
: "${REGISTRY_BASE_URL:?}" "${PUBLISH_JOB_ID:?}" "${SWIFTREGISTRY_TOKEN:?}"
[[ "$PUBLISH_JOB_ID" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || exit 2
[[ "$SWIFTREGISTRY_TOKEN" != *[[:cntrl:]]* ]] || exit 2
url="${REGISTRY_BASE_URL%/}/publish-jobs/$PUBLISH_JOB_ID"
while true; do
  response=$(printf 'Authorization: Bearer %s\n' "$SWIFTREGISTRY_TOKEN" |
    curl --disable --silent --show-error --proto '=https' --max-time 15 --header @- \
      --output /dev/null --write-out '%{http_code}|%header{retry-after}|%{redirect_url}' "$url")
  IFS='|' read -r status delay release <<< "$response"
  case "$status" in
    202) [[ "$delay" =~ ^[1-9][0-9]*$ ]] || delay=60
         sleep "$delay" ;;
    301) [[ "$release" == "${REGISTRY_BASE_URL%/}/"* ]] || exit 1
         printf 'Published: %s\n' "$release"; exit 0 ;;
    *)   printf 'Publish status HTTP %s\n' "$status" >&2; exit 1 ;;
  esac
done
