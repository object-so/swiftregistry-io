#!/usr/bin/env bash
# Swift Registry — 온프레미스 프로덕션 배포 래퍼 (#115).
#
# 🔴 **왜 compose를 직접 부르지 않고 이 래퍼를 쓰는가**
#
# docker compose의 값 우선순위는 **셸 환경변수 > `--env-file` > `.env`** 다.
# direnv가 활성화된 체크아웃에서 `.envrc`가 개발용 `.env`를 이미 export해 두었다면,
# 두 템플릿이 공유하는 이름(`S3_ACCESS_KEY_ID`, `TOKEN_HASH_PEPPER` 등)이 `--env-file`을
# **조용히 무시하고 개발값 그대로** 쓰인다. 공개 배포에 `minioadmin` /
# `change-me-dev-only`가 실리는 사고다.
#
# 이 스크립트는 `env -i`로 환경을 비운 뒤 프로덕션 파일만 로드해 그 경로를 원천 차단한다.
#
# 사용:
#   sudo ./scripts/deploy-prod.sh up          # 빌드 + 기동
#   sudo ./scripts/deploy-prod.sh up --no-build
#   sudo ./scripts/deploy-prod.sh config      # 렌더된 설정 확인(기동 안 함)
#   sudo ./scripts/deploy-prod.sh logs -f caddy
#   sudo ./scripts/deploy-prod.sh down
#
# 환경 파일 기본 경로는 /etc/swiftregistry/prod.env 이며 PROD_ENV_FILE 로 바꿀 수 있다.
# 그 파일은 root:root 0600 이어야 한다(러너 사용자가 읽을 수 없어야 한다).

set -euo pipefail

PROD_ENV_FILE="${PROD_ENV_FILE:-/etc/swiftregistry/prod.env}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

die() { printf '\033[31mERROR\033[0m %s\n' "$1" >&2; exit 1; }
log() { printf '\033[1m%s\033[0m\n' "$1"; }

[ -f "$REPO_ROOT/$COMPOSE_FILE" ] || die "$COMPOSE_FILE 을 찾을 수 없다 (REPO_ROOT=$REPO_ROOT)"
[ -f "$PROD_ENV_FILE" ] || die "$PROD_ENV_FILE 이 없다. .env.prod.example 을 복사해 채울 것"

# 권한 확인 — 시크릿 파일이 느슨하면 배포를 막는다.
perm="$(stat -c '%a' "$PROD_ENV_FILE" 2>/dev/null || stat -f '%Lp' "$PROD_ENV_FILE" 2>/dev/null || echo "?")"
case "$perm" in
	600 | 400) ;;
	*) die "$PROD_ENV_FILE 권한이 $perm 이다. 0600 이어야 한다: sudo chmod 600 $PROD_ENV_FILE" ;;
esac

# 템플릿 자리표시자가 남아 있으면 배포를 막는다 — 빈 시크릿으로 뜨는 것보다 낫다.
if grep -Eq '^(POSTGRES_PASSWORD|MINIO_ROOT_USER|MINIO_ROOT_PASSWORD|S3_ACCESS_KEY_ID|S3_SECRET_ACCESS_KEY|TOKEN_HASH_PEPPER|JWT_SIGNING_SECRET|SESSION_SECRET)=$' "$PROD_ENV_FILE"; then
	die "$PROD_ENV_FILE 에 값이 비어 있는 시크릿이 있다. 전부 생성해 채울 것"
fi

cmd="${1:-}"
[ -n "$cmd" ] || die "명령이 필요하다: up | down | config | logs | ps | pull"
shift || true

# 🔴 핵심: `env -i` 로 환경을 완전히 비우고 시작한다. 이렇게 하면 `.envrc`/셸이 export한
# 개발값(`S3_ACCESS_KEY_ID`, `TOKEN_HASH_PEPPER`, `COMPOSE_PROJECT_NAME` 등)이 끼어들 여지가
# 없고, compose는 `--env-file`만 보게 된다.
#
# 값을 셸로 `source` 하지 **않는다**. env 파일은 셸 스크립트가 아니라 compose의 env 파일
# 문법이며, `REDIRECT_HOSTS=a b c`처럼 공백이 든 값을 sourcing하면 `b: command not found`로
# 깨진다. `env -i`가 이미 환경을 비웠으므로 `--env-file` 하나로 충분하다.
#
# PATH에 docker 실제 경로를 포함시킨다(Docker Desktop 등은 /usr/local/bin 밖일 수 있다).
DOCKER_BIN="$(command -v docker)" || die "docker 를 찾을 수 없다"
DOCKER_DIR="$(dirname "$DOCKER_BIN")"

run_compose() {
	env -i \
		PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${DOCKER_DIR}" \
		HOME="${HOME:-/root}" \
		PROD_ENV_FILE="$PROD_ENV_FILE" \
		COMPOSE_FILE="$COMPOSE_FILE" \
		REPO_ROOT="$REPO_ROOT" \
		sh -euc '
			cd "$REPO_ROOT"
			exec docker compose --env-file "$PROD_ENV_FILE" -f "$COMPOSE_FILE" "$@"
		' sh "$@"
}

case "$cmd" in
	up)
		# 🔴 **기본이 재빌드다.** 이미지가 이미 있으면 compose 의 `up` 은 소스가 바뀌어도 그대로
		# 재사용한다 — pull 후 배포했는데 **성공 로그를 내면서 이전 릴리스를 계속 서빙**하는,
		# 가장 알아채기 어려운 종류의 실패다. 명시적으로 건너뛰려면 `--no-build` 를 준다.
		build_flag="--build"
		rest=""
		for a in "$@"; do
			if [ "$a" = "--no-build" ]; then
				build_flag=""
				log "⚠️  --no-build: 기존 이미지를 그대로 쓴다(소스 변경이 반영되지 않는다)"
			else
				rest="$rest $a"
			fi
		done
		log "프로덕션 스택 기동 ($COMPOSE_FILE, env=$PROD_ENV_FILE, build=${build_flag:-skip})"
		# --wait 로 healthcheck 통과까지 기다린다 — "떴다"가 아니라 "준비됐다"를 확인한다.
		# shellcheck disable=SC2086
		run_compose up -d --wait $build_flag $rest

		# 🔴 Caddyfile 은 bind mount 라 내용만 바뀌면 compose 가 컨테이너를 재생성하지 않고,
		# Caddy 는 파일을 감시하지 않는다 — 즉 라우팅·TLS·보안 헤더 수정이 **조용히 누락**된다.
		# 무중단 reload 로 확실히 반영한다(방금 재생성된 경우엔 같은 설정이라 no-op).
		log "Caddy 설정 리로드(bind-mount 변경 반영)"
		run_compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile \
			|| log "⚠️  caddy reload 실패 — 설정 변경이 반영되지 않았을 수 있다. 로그를 확인할 것"

		log "기동 완료. 스모크 테스트를 실행할 것: ./scripts/smoke-prod.sh"
		;;
	down)
		# 🔴 볼륨 삭제 플래그를 **거부**한다. 통과시키면 pgdata/miniodata/caddydata 가 사라져
		# 각각 DB 손실·아티팩트 손실·인증서 재발급(ACME 주당 5회 한도 소모)을 뜻한다.
		# 주석으로 "지우지 않는다"고 적어두고 인자를 그대로 넘기면 약속이 지켜지지 않는다.
		for a in "$@"; do
			case "$a" in
				-v | --volumes)
					die "이 래퍼는 볼륨 삭제를 허용하지 않는다($a). 정말 필요하면 각 볼륨을 개별로, 백업 후 직접 지울 것"
					;;
			esac
		done
		log "프로덕션 스택 중지 (볼륨은 보존)"
		run_compose down "$@"
		;;
	config | logs | ps | pull)
		run_compose "$cmd" "$@"
		;;
	*)
		die "알 수 없는 명령: $cmd (up | down | config | logs | ps | pull)"
		;;
esac
