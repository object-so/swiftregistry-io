#!/usr/bin/env bash
# Swift Registry — 백업 복구 실증 (#116).
#
# S3 의 백업을 **프로덕션과 분리된 임시 컨테이너**에 복원해, 백업만으로 되살릴 수 있는지 확인한다.
# 프로덕션 데이터베이스·저장소·볼륨에는 쓰지 않는다(읽는 것은 «지금의 행 수» 하나뿐이고, 그것도 선택이다).
#
# 사용:
#   timeout --signal=TERM --kill-after=30s 7200 bash ./scripts/restore-drill.sh  # 성공 표지의 덤프
#   timeout --signal=TERM --kill-after=30s 7200 bash ./scripts/restore-drill.sh db/<이름>.dump
# macOS에서는 GNU coreutils의 gtimeout을 사용한다. 상한은 cleanup을 포함한다.
#
# 확인하는 것:
#   1) 덤프가 빈 데이터베이스에 오류 없이 복원된다 — 테이블별 행 수를 출력한다
#   2) 백업의 객체가 빈 저장소에 복원된다 — 객체 수가 백업과 같다
#   3) 참조 무결성: 복원한 DB 의 모든 아티팩트 행이 가리키는 객체가 복원한 저장소에 있고,
#      크기와 SHA-256 이 행에 적힌 값과 같다(DRILL_CHECKSUM_LIMIT 개까지, 기본 200. 0 이면 전부)
# 하나라도 어긋나면 0 이 아닌 코드로 끝난다.
#
# 설정 파일은 백업과 같다(BACKUP_ENV_FILE, 기본 ~/.config/swiftregistry/backup.env).
# 실증에는 그 자격증명에 **읽기 권한**이 있어야 한다.
#
# 임시 컨테이너·네트워크는 끝날 때 지운다(이 스크립트가 만든 것만, ID 로).

set -euo pipefail

die() { printf '\033[31mERROR\033[0m %s\n' "$1" >&2; exit 1; }
log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$1"; }

PROJECT="${BACKUP_COMPOSE_PROJECT:-swiftregistry-prod}"
BACKUP_ENV_FILE="${BACKUP_ENV_FILE:-${HOME:?HOME 이 없다}/.config/swiftregistry/backup.env}"
LIMIT="${DRILL_CHECKSUM_LIMIT:-200}"
# 숫자가 아니거나 음수면 내용 대조가 통째로 건너뛰어져, 손상된 백업이 «통과»로 보고된다.
case "$LIMIT" in '' | *[!0-9]*) printf 'ERROR DRILL_CHECKSUM_LIMIT 는 0 이상의 정수여야 한다(0 은 전부): %s\n' "$LIMIT" >&2; exit 1 ;; esac
MEMORY_STORAGE="${DRILL_MEMORY_STORAGE:-0}"
case "$MEMORY_STORAGE" in 0 | 1) ;; *) die "DRILL_MEMORY_STORAGE 는 0 또는 1이어야 한다" ;; esac
dump_key="${1:-}"

[ -f "$BACKUP_ENV_FILE" ] || die "백업 설정 파일이 없다: $BACKUP_ENV_FILE"
perm="$(stat -c '%a' "$BACKUP_ENV_FILE" 2>/dev/null || stat -f '%Lp' "$BACKUP_ENV_FILE" 2>/dev/null || echo "?")"
case "$perm" in
	600 | 400) ;;
	*) die "$BACKUP_ENV_FILE 권한이 $perm 이다. 0600 이어야 한다" ;;
esac
if grep -Evq '^[A-Z_][A-Z0-9_]*=[A-Za-z0-9._:/+=-]*$' "$BACKUP_ENV_FILE"; then
	die "$BACKUP_ENV_FILE 에 KEY=VALUE 가 아닌 줄이 있다(따옴표·공백·주석·빈 줄 없이 적을 것)"
fi
case "$dump_key" in
	"" | db/*.dump) ;;
	*) die "덤프 이름은 db/<이름>.dump 형태여야 한다: $dump_key" ;;
esac
case "$dump_key" in *[!A-Za-z0-9._/-]*) die "덤프 이름에 쓸 수 없는 문자가 있다: $dump_key" ;; esac

# 이미지는 스택이 이미 쓰는 것을 쓴다(새 이미지를 끌어오지 않는다).
stack_image() {
	docker ps -a --filter "label=com.docker.compose.project=$PROJECT" --filter "label=com.docker.compose.service=$1" --format '{{.Image}}' | head -1
}
pg_image="${DRILL_PG_IMAGE:-$(stack_image postgres)}"
minio_image="${DRILL_MINIO_IMAGE:-$(stack_image minio)}"
mc_image="${BACKUP_MC_IMAGE:-$(stack_image minio-init)}"
[ -n "$pg_image" ] && [ -n "$minio_image" ] && [ -n "$mc_image" ] \
	|| die "스택에서 postgres·minio·mc 이미지를 찾지 못했다(DRILL_PG_IMAGE·DRILL_MINIO_IMAGE·BACKUP_MC_IMAGE 로 지정할 것)"
pg_storage="" ; minio_storage=""
if [ "$MEMORY_STORAGE" = 1 ]; then
	pgdata="$(docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$pg_image" | sed -n 's/^PGDATA=//p')" \
		|| die "RAM 복구용 PostgreSQL 이미지 설정을 확인할 수 없다"
	[ "$pgdata" = /var/lib/postgresql/data ] || die "RAM 모드는 PGDATA=/var/lib/postgresql/data 이미지만 지원한다"
	pg_storage="--tmpfs=/var/lib/postgresql/data:rw,nosuid,noexec,size=512m"
	minio_storage="--tmpfs=/data:rw,nosuid,noexec,size=512m"
fi
_sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-64; }

umask 077
work="$(mktemp -d)"
net="" ; c_pg="" ; c_minio="" ; c_mc=""
cleanup() {
	local rc=$? failed=0 remaining volumes volume
	trap - EXIT
	for c in "$c_mc" "$c_minio" "$c_pg"; do
		[ -n "$c" ] || continue
		volumes=""
		if ! volumes="$(docker inspect --format '{{range .Mounts}}{{if eq .Type "volume"}}{{println .Name}}{{end}}{{end}}' "$c" 2>/dev/null)"; then failed=1; fi
		if ! docker rm -f -v "$c" >/dev/null 2>&1; then failed=1; fi
		if ! remaining="$(docker ps -aq --filter "id=$c" 2>/dev/null)" || [ -n "$remaining" ]; then failed=1; fi
		# These runs create only anonymous volumes; no existing named volume is mounted.
		for volume in $volumes; do
			if ! remaining="$(docker volume ls -q --filter "name=$volume" 2>/dev/null)" || [ -n "$remaining" ]; then
				printf 'ERROR 복구 볼륨 정리 실패: %s\n' "$volume" >&2
				failed=1
			fi
		done
	done
	if [ -n "$net" ]; then
		if ! docker network rm "$net" >/dev/null 2>&1; then failed=1; fi
		if ! remaining="$(docker network ls -q --filter "id=$net" 2>/dev/null)" || [ -n "$remaining" ]; then failed=1; fi
	fi
	if ! rm -rf "$work" || [ -e "$work" ] || [ -L "$work" ]; then failed=1; fi
	if [ "$failed" -ne 0 ]; then
		printf 'ERROR 복구 자원 정리 실패 — 실행 식별자의 소유 자원을 대조할 것: %s\n' "${id:-unknown}" >&2
		[ "$rc" -ne 0 ] || rc=1
	fi
	exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
chmod 0700 "$work"
id="drill-$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n')"
log "복구 실행: $id"

# 도우미 컨테이너는 스크립트가 끝날 때까지 살아 있어야 한다(큰 백업의 복원이나 전수 대조는 한 시간을 넘길 수
# 있다) — 스스로 끝나지 않게 두고, 정리는 위의 trap 이 한다.
# 임시 저장소의 자격증명은 이 실행에서만 쓰는 무작위 값이다. 컨테이너는 격리된 네트워크에만 붙고 포트를 열지 않는다.
tmp_key="$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
tmp_secret="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
# A bounded caller deadline must cover this script and its cleanup (see backup.md).
printf 'MINIO_ROOT_USER=%s\nMINIO_ROOT_PASSWORD=%s\nTMP_KEY=%s\nTMP_SECRET=%s\n' \
	"$tmp_key" "$tmp_secret" "$tmp_key" "$tmp_secret" > "$work/drill.env"
chmod 0600 "$work/drill.env"
net="$(docker network create --label "io.swiftregistry.restore-run=$id" "$id")" || die "임시 네트워크를 만들 수 없다"
c_pg="$(docker run -d --log-driver none --name "$id-pg" --label "io.swiftregistry.restore-run=$id" --cpus 1 --memory 1g \
	${pg_storage:+"$pg_storage"} --network "$id" --network-alias pg -e POSTGRES_HOST_AUTH_METHOD=trust "$pg_image")" || die "임시 postgres 를 띄울 수 없다"
c_minio="$(docker run -d --log-driver none --name "$id-minio" --label "io.swiftregistry.restore-run=$id" --cpus 1 --memory 1g \
	${minio_storage:+"$minio_storage"} --network "$id" --network-alias store --env-file "$work/drill.env" "$minio_image" server /data)" \
	|| die "임시 minio 를 띄울 수 없다"
c_mc="$(docker run -d --log-driver none --name "$id-mc" --label "io.swiftregistry.restore-run=$id" --cpus 0.5 --memory 512m \
	--user "$(id -u):$(id -g)" --read-only --cap-drop ALL --security-opt no-new-privileges \
	--tmpfs /tmp:rw,nosuid,noexec,size=64m --network "$id" --entrypoint /bin/sh \
	-e MC_CONFIG_DIR=/tmp/mc --env-file "$work/drill.env" \
	-v "$BACKUP_ENV_FILE:/run/backup.env:ro" "$mc_image" -c 'while :; do sleep 3600; done')" || die "mc 컨테이너를 띄울 수 없다"
[ -z "${DRILL_EXTRA_NETWORK:-}" ] || docker network connect "$DRILL_EXTRA_NETWORK" "$c_mc" || die "네트워크 연결 실패: $DRILL_EXTRA_NETWORK"

mc_sh() { docker exec -i "$c_mc" /bin/sh -euc "$1"; }
# Ignore the initialization-only Unix socket server, which is stopped before the final TCP listener starts.
for _ in $(seq 1 30); do
	docker exec "$c_pg" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1 && break
	sleep 1
done
docker exec "$c_pg" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1 || die "임시 postgres 가 준비되지 않았다"
for _ in $(seq 1 30); do
	mc_sh 'printf "%s\n%s\n" "$TMP_KEY" "$TMP_SECRET" | mc alias set tmp http://store:9000 >/dev/null 2>&1' && break
	sleep 1
done
mc_sh 'mc ls tmp >/dev/null' || die "임시 저장소에 접속할 수 없다"
mc_sh '. /run/backup.env; printf "%s\n%s\n" "$BACKUP_ACCESS_KEY_ID" "$BACKUP_SECRET_ACCESS_KEY" | mc alias set dst "$BACKUP_S3_ENDPOINT" >/dev/null' \
	|| die "백업 저장소에 접속할 수 없다"

# ── 1) 덤프 복원 ─────────────────────────────────────────────────────────────
if [ -z "$dump_key" ]; then
	mc_sh '. /run/backup.env; mc cat "dst/$BACKUP_S3_BUCKET/last-success.json"' > "$work/marker.json" || die "성공 표지를 읽을 수 없다"
	dump_key="$(sed -n 's/.*"dump":"\(db\/[A-Za-z0-9._-]*\.dump\)".*/\1/p' "$work/marker.json")"
	[ -n "$dump_key" ] || die "성공 표지에서 덤프 이름을 읽지 못했다"
	log "성공 표지: $(cat "$work/marker.json")"
fi
log "덤프 복원: $dump_key"
docker exec -i -e DUMP_KEY="$dump_key" "$c_mc" /bin/sh -euc '. /run/backup.env; mc cat "dst/$BACKUP_S3_BUCKET/$DUMP_KEY"' > "$work/db.dump" \
	|| die "덤프를 내려받을 수 없다: $dump_key"
[ -s "$work/db.dump" ] || die "내려받은 덤프가 비어 있다"
docker exec "$c_pg" createdb -U postgres drill || die "임시 데이터베이스를 만들 수 없다"
docker exec -i "$c_pg" pg_restore -U postgres -d drill --no-owner --no-acl --exit-on-error < "$work/db.dump" \
	|| die "pg_restore 실패"
# `-i` 를 주지 않는다 — 아래 `while read` 반복 안에서 부르므로, 표준 입력을 물려주면 남은 줄을 먹어 버린다.
psql_drill() { docker exec "$c_pg" psql -U postgres -d drill -v ON_ERROR_STOP=1 -At "$@" < /dev/null; }
tables="$(psql_drill -c "select tablename from pg_tables where schemaname='public' order by 1")"
[ -n "$tables" ] || die "복원한 데이터베이스에 테이블이 없다"
# 지금 서비스 중인 DB 의 행 수를 참고로 함께 보여 준다(백업 뒤에 쓰인 행만큼 다를 수 있다 — 판정에는 쓰지 않는다).
live_pg="$(docker ps -q --filter "label=com.docker.compose.project=$PROJECT" --filter "label=com.docker.compose.service=postgres" | head -1)"
printf '%-36s %10s %10s\n' "테이블" "복원" "현재"
while IFS= read -r t; do
	case "$t" in *[!a-z0-9_]*) die "예상하지 못한 테이블 이름: $t" ;; esac
	restored="$(psql_drill -c "select count(*) from \"$t\"")"
	live="-"
	if [ -n "$live_pg" ]; then
		live="$(docker exec -e T="$t" "$live_pg" sh -c 'psql -U "$POSTGRES_USER" "$POSTGRES_DB" -At -c "select count(*) from \"$T\""' < /dev/null 2>/dev/null || echo "?")"
	fi
	printf '%-36s %10s %10s\n' "$t" "$restored" "$live"
done <<EOT
$tables
EOT

# ── 2) 객체 복원 ─────────────────────────────────────────────────────────────
log "객체 복원"
mc_sh 'mc mb --quiet tmp/artifacts >/dev/null' || die "임시 버킷을 만들 수 없다"
# 목록을 먼저 센다. 아티팩트가 아직 하나도 없으면 백업에 `artifacts/` 자체가 없고, 없는 경로를 복사하려 하면
# `mc mirror` 가 «없는 객체»로 실패한다(프로덕션 첫 실증에서 실측) — 빈 백업은 실패가 아니다.
# 목록 조회의 실패(권한·네트워크)는 «0개»와 구별해 실패로 처리한다.
mc_sh '. /run/backup.env; mc ls --recursive "dst/$BACKUP_S3_BUCKET/artifacts/"' > "$work/backup.ls" || die "백업의 객체 목록을 읽을 수 없다"
n_backup="$(wc -l < "$work/backup.ls" | tr -d ' ')"
if [ "$n_backup" -gt 0 ]; then
	mc_sh '. /run/backup.env; mc mirror --quiet "dst/$BACKUP_S3_BUCKET/artifacts" tmp/artifacts >/dev/null' || die "객체 복원 실패"
fi
n_restored="$(mc_sh 'mc ls --recursive tmp/artifacts' | wc -l | tr -d ' ')"
log "객체 수: 백업 $n_backup · 복원 $n_restored"
[ "$n_backup" = "$n_restored" ] || die "복원한 객체 수가 백업과 다르다"

# ── 3) 참조 무결성 ───────────────────────────────────────────────────────────
has_artifacts="$(psql_drill -c "select count(*) from pg_tables where schemaname='public' and tablename='artifacts'")"
missing=0 ; mismatched=0 ; checked=0 ; rows=0
if [ "$has_artifacts" = 1 ]; then
	psql_drill -F '	' -c "select storage_key, checksum, byte_size from artifacts order by storage_key" > "$work/artifacts.tsv"
	rows="$(wc -l < "$work/artifacts.tsv" | tr -d ' ')"
	while IFS='	' read -r key sum size; do
		[ -n "$key" ] || continue
		if ! docker exec -e K="$key" "$c_mc" /bin/sh -c 'mc stat "tmp/artifacts/$K" >/dev/null 2>&1' < /dev/null; then
			missing=$((missing + 1)); printf '빠진 객체: %s\n' "$key" >&2
			continue
		fi
		if [ "$LIMIT" = 0 ] || [ "$checked" -lt "$LIMIT" ]; then
			docker exec -e K="$key" "$c_mc" /bin/sh -c 'mc cat "tmp/artifacts/$K"' < /dev/null > "$work/obj"
			if [ "$(wc -c < "$work/obj" | tr -d ' ')" != "$size" ] || [ "$(_sha < "$work/obj")" != "$sum" ]; then
				mismatched=$((mismatched + 1)); printf '내용이 다른 객체: %s\n' "$key" >&2
			fi
			checked=$((checked + 1))
		fi
	done < "$work/artifacts.tsv"
fi
log "참조 무결성: 아티팩트 행 $rows · 빠진 객체 $missing · 내용 대조 $checked 개 중 불일치 $mismatched"
[ "$missing" -eq 0 ] && [ "$mismatched" -eq 0 ] || die "복원한 데이터베이스가 가리키는 객체가 복원한 저장소와 맞지 않는다"

log "복구 실증 통과: $dump_key"
