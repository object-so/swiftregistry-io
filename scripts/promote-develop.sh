#!/usr/bin/env bash
# develop의 검증된 SHA를 main으로 fast-forward한다. 기본은 확인만 하고, --execute일 때만 push한다.
set -euo pipefail

die() { printf 'promote: %s\n' "$1" >&2; exit 1; }

execute=false
if [ "${1:-}" = --execute ]; then execute=true; shift; fi
[ "$#" = 1 ] || die "사용법: $0 [--execute] <develop 전체 SHA>"
sha="$1"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "전체 SHA가 필요하다"

remote_head() { git ls-remote --exit-code origin "refs/heads/$1" | cut -f1; }
develop="$(remote_head develop)" || die "원격 develop을 읽지 못했다"
main="$(remote_head main)" || die "원격 main을 읽지 못했다"
[ "$develop" = "$sha" ] || die "원격 develop($develop)이 검증 대상과 다르다"

git fetch --quiet origin "$sha" "$main"
git merge-base --is-ancestor "$main" "$sha" || die "fast-forward할 수 없다"

repo=repos/object-so/swiftregistry-io/actions
run="$(gh api "$repo/runs?head_sha=$sha&event=push&branch=develop&per_page=100" \
	--jq '[.workflow_runs[] | select(.name == "CI" and .head_sha == "'"$sha"'")] | sort_by(.run_attempt) | last | [.id, .run_attempt] | @tsv')"
[ -n "$run" ] || die "이 SHA의 develop push CI가 없다"
run_id="${run%%$'\t'*}"; attempt="${run##*$'\t'}"
result="$(gh api --paginate "$repo/runs/$run_id/attempts/$attempt/jobs?per_page=100" \
	--jq '.jobs[] | select(.name == "ci-success") | .conclusion')"
[ "$result" = success ] || die "ci-success가 success가 아니다(${result:-없음})"

if [ "$execute" != true ]; then
	printf '승급 가능: %s -> %s\n' "$main" "$sha"
	exit 0
fi
# 검사와 push 사이에 원격이 움직였으면 멈춘다.
[ "$(remote_head develop)" = "$sha" ] && [ "$(remote_head main)" = "$main" ] || die "원격이 검증 중에 바뀌었다"
git push origin "$sha:refs/heads/main"
[ "$(remote_head main)" = "$sha" ] || die "push 뒤 원격 main이 대상과 다르다"
printf '승급 완료: %s\n' "$sha"
