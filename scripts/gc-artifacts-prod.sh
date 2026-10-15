#!/usr/bin/env bash
# Single-host GC entry point. Shares backup-prod.sh's Docker-daemon lock for the
# entire run; no schedule, deployment, secret copy, image build or permission change.
# Usage: scripts/gc-artifacts-prod.sh --minimum-age-hours <approved hours> --writers-fenced
set -euo pipefail

die() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }
age=""; fenced=0
while [ "$#" -gt 0 ]; do
	case "$1" in
		--minimum-age-hours)
			[ "$#" -ge 2 ] && [ -z "$age" ] || die "minimum age is required exactly once"
			age="$2"; shift 2 ;;
		--writers-fenced) fenced=1; shift ;;
		*) die "expected --minimum-age-hours <positive decimal hours> --writers-fenced" ;;
	esac
done
[[ "$age" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] && [[ "$age" =~ [1-9] ]] \
	|| die "minimum age must be a positive decimal number; no default retention policy"
LC_ALL=C awk -v age="$age" 'BEGIN { seconds = age * 3600; text = tolower(sprintf("%.17g", seconds)); exit !(seconds > 0 && text !~ /inf|nan/) }' \
	|| die "minimum age must produce a finite positive duration"
[ "$fenced" = 1 ] || die "writer rollout/drain must be confirmed with --writers-fenced"

PROJECT="${BACKUP_COMPOSE_PROJECT:-swiftregistry-prod}"
api="$(docker ps -q --filter "label=com.docker.compose.project=$PROJECT" --filter label=com.docker.compose.service=api)"
[ -n "$api" ] && [ "$(printf '%s\n' "$api" | wc -l | tr -d ' ')" = 1 ] || die "expected exactly one running API container"
# The API image contains RegistryWorker and its existing DB/S3 secret-file configuration.
# Legacy idle workers ignore arguments, so bound this owned help probe inside the container.
docker exec "$api" /usr/bin/timeout --kill-after=1s 5s /app/RegistryWorker gc --help >/dev/null \
	|| die "deployed image does not provide a responding GC command"
image="$(docker inspect --format '{{.Image}}' "$api")"
[ -n "$image" ] || die "cannot identify the deployed image"
lock_id=""; gc_complete=0
cleanup() {
	if [ -n "$lock_id" ]; then
		if [ "$gc_complete" = 1 ]; then
			docker rm -f -v "$lock_id" >/dev/null 2>&1 \
				|| die "GC completed but lock release failed; verify quiescence and approved recovery before retrying"
		else
			printf 'GC failed or completion is unknown: retaining lock %s; do not release before verified quiescence and approved recovery.\n' "$lock_id" >&2
		fi
	fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
LOCK="${PROJECT}-backup-lock"
lock_id="$(docker run -d --rm --pull never --name "$LOCK" --network none --entrypoint /bin/sh "$image" \
	-c 'while :; do sleep 3600; done')" || { lock_id=""; die "backup/GC lock unavailable; do not remove an existing lock automatically"; }
[ -n "$lock_id" ] || die "cannot identify the acquired lock"
docker exec "$api" /app/RegistryWorker gc --minimum-age-hours "$age" --writers-fenced
gc_complete=1
