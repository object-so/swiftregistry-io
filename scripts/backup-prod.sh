#!/usr/bin/env bash
# Swift Registry — 온프레미스 프로덕션 백업 (#116).
#
# PostgreSQL 논리 덤프와 MinIO 아티팩트 버킷을 **호스트 밖의 S3 버킷**으로 보낸다.
# 하루 한 번 systemd 사용자 타이머가 부른다(infra/systemd/). 손으로 불러도 된다.
#
# 사용:
#   ./scripts/backup-prod.sh            # 백업 한 번
#
# 설정 파일(BACKUP_ENV_FILE, 기본 ~/.config/swiftregistry/backup.env — **0600, 저장소 밖**):
#   BACKUP_S3_BUCKET=...                # 백업을 받을 버킷
#   BACKUP_S3_ENDPOINT=https://s3.ap-northeast-2.amazonaws.com
#   BACKUP_ACCESS_KEY_ID=...            # 그 버킷에 쓰기만 하는 전용 자격증명
#   BACKUP_SECRET_ACCESS_KEY=...
# `KEY=VALUE` 만 적는다(따옴표·공백·주석 없이). 이 파일은 컨테이너의 `sh` 가 그대로 읽는다.
#
# 🔴 **순서가 일관성을 만든다: 덤프를 먼저 뜨고, 객체를 그 뒤에 복사한다.** 발행 경로는 객체를 먼저
# 쓰고 DB 행을 나중에 커밋한다. 그래서 덤프에 있는 행이 가리키는 객체는 덤프 시점에 이미 저장소에
# 있다. 복사가 끝날 때까지 GC 삭제도 막아야 하므로 gc-artifacts-prod.sh와 같은 잠금을 쓴다.
# 순서를 뒤집거나 GC와 겹치면 덤프가 백업에 없는 객체를 가리킬 수 있다. 덤프보다 객체가 많은 것은 해가 없다.
#
# 🔴 **시크릿은 이 스크립트의 변수·인자·환경에 싣지 않는다.** MinIO 자격증명은 api 컨테이너가 쓰는
# 시크릿 파일을 그대로 읽기 전용으로 마운트하고, S3 자격증명은 설정 파일을 읽기 전용으로 마운트한다.
# 컨테이너 안에서는 셸 내장 명령(`printf`)으로 `mc` 의 표준 입력에 넣는다 — 프로세스 인자에 남지 않는다.
#
# 🔴 **조용히 실패하지 않는다.** 실패는 0 이 아닌 코드로 끝난다. 성공 표지(`last-success.json`)는
# 덤프·객체 복사 검사를 통과한 뒤 작성 시도한다. 이후 잠금 해제 실패는 별도 오류이며 표지를 되돌리지 않는다.
# 호스트 밖 감시는 표지의 나이를 본다.

set -euo pipefail

die() { printf '\033[31mERROR\033[0m %s\n' "$1" >&2; exit 1; }
log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$1"; }

PROJECT="${BACKUP_COMPOSE_PROJECT:-swiftregistry-prod}"
BACKUP_ENV_FILE="${BACKUP_ENV_FILE:-${HOME:?HOME 이 없다}/.config/swiftregistry/backup.env}"

[ -f "$BACKUP_ENV_FILE" ] || die "백업 설정 파일이 없다: $BACKUP_ENV_FILE"
perm="$(stat -c '%a' "$BACKUP_ENV_FILE" 2>/dev/null || stat -f '%Lp' "$BACKUP_ENV_FILE" 2>/dev/null || echo "?")"
case "$perm" in
	600 | 400) ;;
	*) die "$BACKUP_ENV_FILE 권한이 $perm 이다. 0600 이어야 한다" ;;
esac
# 컨테이너의 sh 가 이 파일을 실행(source)하므로, 대입문이 아닌 줄이 있으면 거부한다.
if grep -Evq '^[A-Z_][A-Z0-9_]*=[A-Za-z0-9._:/+=-]*$' "$BACKUP_ENV_FILE"; then
	die "$BACKUP_ENV_FILE 에 KEY=VALUE 가 아닌 줄이 있다(따옴표·공백·주석·빈 줄 없이 적을 것)"
fi
for k in BACKUP_S3_BUCKET BACKUP_S3_ENDPOINT BACKUP_ACCESS_KEY_ID BACKUP_SECRET_ACCESS_KEY; do
	grep -q "^$k=." "$BACKUP_ENV_FILE" || die "$BACKUP_ENV_FILE 에 $k 가 없다"
done

work="" ; lock_id="" ; backup_complete=0
cleanup() {
	[ -z "$work" ] || rm -rf "$work"
	if [ -n "$lock_id" ]; then
		if [ "$backup_complete" = 1 ]; then
			docker rm -f -v "$lock_id" >/dev/null 2>&1 \
				|| die "백업은 완료했지만 잠금 해제 실패: 작업 종료와 승인된 복구를 확인하기 전 재실행하지 않을 것"
		else
			log "백업 종료 불명/실패: 잠금 $lock_id 보존. 진행 중인 백업·GC가 없다는 확인과 승인된 복구 전에는 해제하지 않을 것"
		fi
	fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# ── Docker 와 스택이 준비될 때까지 기다린다 ─────────────────────────────────
# 부팅 직후에 타이머가 놓친 실행을 바로 돌리면 Docker 나 컨테이너가 아직 없을 수 있다. 바로 실패하면 다음
# 실행은 하루 뒤다. 기본 10분까지 기다린다.
WAIT="${BACKUP_WAIT_SECONDS:-600}"
case "$WAIT" in '' | *[!0-9]*) die "BACKUP_WAIT_SECONDS 는 0 이상의 정수여야 한다: $WAIT" ;; esac
# «실행 중»만으로는 부족하다 — 컨테이너가 떠 있어도 PostgreSQL 이나 MinIO 가 아직 초기화 중일 수 있다.
# 백업에 필요한 두 서비스를 **직접** 확인한다:
#   · postgres: 컨테이너 안의 `pg_isready` 가 접속을 받는다고 답해야 한다.
#   · minio: 컨테이너 안에서 준비 상태 엔드포인트가 성공해야 한다.
# 🔴 api 의 상태(healthy)는 보지 않는다. api 의 준비 상태는 Redis 등 백업과 무관한 것에도 달려 있어서, 앱이
# 장애 중일 때 — 백업이 가장 필요한 때 — 멀쩡한 DB 와 저장소의 백업까지 막게 된다. api 컨테이너는 설정(시크릿
# 파일의 위치, 버킷 이름)을 읽는 데만 쓰므로 **멈춰 있어도 된다**(있기만 하면 된다).
one() { docker ps -q --filter "label=com.docker.compose.project=$PROJECT" --filter "label=com.docker.compose.service=$1" 2>/dev/null | head -1; }
ready() {
	_pg="$(one postgres)"; _mn="$(one minio)"
	[ -n "$_pg" ] && [ -n "$_mn" ] || return 1
	# The initialization-only server accepts Unix sockets before its restart; require the final TCP listener.
	docker exec "$_pg" sh -c 'pg_isready -h 127.0.0.1 -q -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1 || return 1
	docker exec "$_mn" curl -fsS -o /dev/null --max-time 5 http://127.0.0.1:9000/minio/health/ready >/dev/null 2>&1 || return 1
}
_waited=0
until ready; do
	[ "$_waited" -lt "$WAIT" ] || die "스택이 준비되지 않았다(${WAIT}초 대기). postgres 가 접속을 받는지, minio 가 요청을 받는지 확인할 것"
	[ "$_waited" -gt 0 ] || log "스택이 준비되기를 기다린다(최대 ${WAIT}초)"
	sleep 5
	_waited=$((_waited + 5))
done

# $2 가 `-a` 면 멈춘 컨테이너도 찾는다.
container() {
	_c="$(docker ps -q ${2:+"$2"} --filter "label=com.docker.compose.project=$PROJECT" --filter "label=com.docker.compose.service=$1")"
	[ -n "$_c" ] || die "$1 컨테이너가 없다(프로젝트 $PROJECT)"
	[ "$(printf '%s\n' "$_c" | wc -l | tr -d ' ')" = 1 ] || die "$1 컨테이너가 둘 이상이다"
	printf '%s' "$_c"
}
pg="$(container postgres)"
api="$(container api -a)"
minio="$(container minio)"

# api 컨테이너가 쓰는 시크릿 파일의 호스트 경로와, 스택의 네트워크·이미지를 컨테이너에서 읽는다.
secret_source() {
	_p="$(docker inspect --format "{{range .Mounts}}{{if eq .Destination \"/run/secrets/$1\"}}{{.Source}}{{end}}{{end}}" "$api")"
	[ -n "$_p" ] || die "api 컨테이너에 /run/secrets/$1 마운트가 없다"
	printf '%s' "$_p"
}
key_id_file="$(secret_source s3_access_key_id)"
secret_key_file="$(secret_source s3_secret_access_key)"
network="$(docker inspect --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$minio" | awk '{print $1}')"
[ -n "$network" ] || die "minio 컨테이너의 네트워크를 찾지 못했다"
bucket="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$api" | sed -n 's/^S3_BUCKET_ARTIFACTS=//p')"
[ -n "$bucket" ] || die "api 컨테이너에서 아티팩트 버킷 이름을 찾지 못했다"
# mc 이미지는 스택이 이미 쓰는 것을 쓴다(새 이미지를 끌어오지 않는다).
mc_image="${BACKUP_MC_IMAGE:-$(docker ps -a --filter "label=com.docker.compose.project=$PROJECT" --filter "label=com.docker.compose.service=minio-init" --format '{{.Image}}' | head -1)}"
[ -n "$mc_image" ] || die "mc 이미지를 찾지 못했다(minio-init 컨테이너가 없다). BACKUP_MC_IMAGE 로 지정할 것"

# ── 한 번에 하나만 ───────────────────────────────────────────────────────────
# 타이머 실행과 손으로 돌린 실행이 겹치면, 먼저 시작해 늦게 끝난 쪽이 성공 표지를 **더 오래된 덤프**로 되돌린다.
# 그러면 기본 복구가 옛 덤프를 고르고 감시는 그것을 최신으로 본다.
# 잠금은 배포 스크립트와 같은 방식 — Docker 데몬 안의 **이름 붙은 실행 중 컨테이너**다. 같은 이름의 컨테이너는
# 하나만 만들 수 있고(원자적이며, 만드는 것과 소유를 기록하는 것이 한 동작이다), 끝날 때 ID 로 지운다.
# 🔴 잠금 컨테이너는 **스스로 끝나지 않는다.** 정해진 시간 뒤에 끝나게 하면, 그보다 오래 걸리는 백업(큰 버킷, 느린
# 회선) 도중에 이름이 풀려 다른 실행이 끼어든다. 실패와 신호(SIGTERM 포함 — 타이머의 실행 제한이 보내는
# 신호다)에서도 작업 종료를 입증하지 못하므로 보존한다. 성공 표지까지 쓴 실행만 trap에서 해제한다.
# 실패·강제 종료로 남으면 다음 백업과 GC가 중단되어 감시가 알린다.
# 호스트가 재부팅되면 컨테이너는 사라진다(재시작 정책이 없다).
LOCK="${PROJECT}-backup-lock"
lock_id="$(docker run -d --rm --name "$LOCK" --network none --entrypoint /bin/sh "$mc_image" -c 'while :; do sleep 3600; done' 2>/dev/null)" \
	|| { lock_id=""; die "백업/GC 잠금을 얻지 못했다($LOCK). 다른 작업 또는 종료 불명 잠금을 확인할 것 — 자동 해제하지 않는다"; }
[ -n "$lock_id" ] || die "백업 잠금의 ID 를 얻지 못했다"

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
work="$(mktemp -d)"
chmod 0700 "$work"

# ── 1) 덤프 ──────────────────────────────────────────────────────────────────
# 컨테이너 안에서 로컬 소켓으로 접속한다(비밀번호가 필요 없다). 사용자·DB 이름은 컨테이너 환경에서 읽는다.
log "PostgreSQL 덤프"
docker exec "$pg" sh -c 'exec pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"' > "$work/db.dump" \
	|| die "pg_dump 실패"
dump_bytes="$(wc -c < "$work/db.dump" | tr -d ' ')"
[ "$dump_bytes" -gt 0 ] || die "덤프 크기가 0 이다"
# 읽을 수 있는 덤프인지 확인한다(잘린 파일은 여기서 걸린다).
docker exec -i "$pg" pg_restore --list < "$work/db.dump" > "$work/db.list" || die "덤프를 읽을 수 없다(pg_restore --list 실패)"
grep -q 'TABLE DATA' "$work/db.list" || die "덤프에 테이블 데이터가 없다"
chmod 0444 "$work/db.dump"

# ── 2) 업로드와 복사 ─────────────────────────────────────────────────────────
log "S3 로 업로드(덤프 ${dump_bytes} bytes, 아티팩트 버킷 ${bucket})"
docker run --rm -i --network "$network" --entrypoint /bin/sh \
	-e STAMP="$stamp" -e DUMP_BYTES="$dump_bytes" -e SRC_BUCKET="$bucket" \
	-v "$BACKUP_ENV_FILE:/run/backup.env:ro" \
	-v "$key_id_file:/run/src_key_id:ro" \
	-v "$secret_key_file:/run/src_secret_key:ro" \
	-v "$work/db.dump:/run/db.dump:ro" \
	"$mc_image" -euc '
		. /run/backup.env
		export MC_CONFIG_DIR=/tmp/mc
		printf "%s\n%s\n" "$(cat /run/src_key_id)" "$(cat /run/src_secret_key)" \
			| mc alias set src http://minio:9000 >/dev/null
		printf "%s\n%s\n" "$BACKUP_ACCESS_KEY_ID" "$BACKUP_SECRET_ACCESS_KEY" \
			| mc alias set dst "$BACKUP_S3_ENDPOINT" >/dev/null
		dst="dst/$BACKUP_S3_BUCKET"
		mc cp --quiet /run/db.dump "$dst/db/$STAMP.dump"
		# 지우지 않는 복사다(--remove 없음). 원본에서 사라진 객체가 있어도 백업에서는 남는다.
		mc mirror --quiet "src/$SRC_BUCKET" "$dst/artifacts"
		# 복사 뒤에 원본에만 있는 객체가 남았는지 확인한다. `mc diff` 는 차이마다 한 줄을 내고,
		# 백업에만 있는 것(이전 실행이 복사한 것)은 `>` 로 시작한다 — 그 밖의 줄은 빠진 객체다.
		missing=0
		mc diff "src/$SRC_BUCKET" "$dst/artifacts" > /tmp/diff
		while IFS= read -r line; do
			case "$line" in ">"*) ;; *) missing=$((missing + 1)); printf "빠진 객체: %s\n" "$line" >&2 ;; esac
		done < /tmp/diff
		[ "$missing" -eq 0 ] || { echo "🔴 복사 뒤에도 백업에 없는 객체가 $missing 개 있다" >&2; exit 1; }
		# 덤프·객체 복사 검사가 끝났다 — 성공 표지 작성을 시도한다.
		printf "{\"finished\":\"%s\",\"dump\":\"db/%s.dump\",\"dump_bytes\":%s}\n" "$STAMP" "$STAMP" "$DUMP_BYTES" \
			| mc pipe --quiet "$dst/last-success.json"
	' || die "업로드·복사·표지 작성의 완료를 확인하지 못했다 — 남은 잠금과 실제 작업 상태를 확인할 것"

backup_complete=1
log "백업 완료: db/$stamp.dump"
