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
# 사용 (환경 파일이 ~/.config/swiftregistry/prod.env 인 권장 구성 — **sudo 없이**):
#   /path/to/controller/deploy deploy v0.13.0  # 설치된 controller에서 같은 잠금으로 배포
#   ./scripts/deploy-prod.sh up          # 빌드 + 기동 + Caddy 리로드
#   ./scripts/deploy-prod.sh up --no-build
#   ./scripts/deploy-prod.sh smoke       # 환경 파일의 호스트명으로 스모크 테스트
#   ./scripts/deploy-prod.sh config      # 렌더된 설정 확인(시크릿은 마스킹됨)
#   ./scripts/deploy-prod.sh logs -f caddy
#   ./scripts/deploy-prod.sh down
#
# 환경 파일은 다음 순서로 찾으며 PROD_ENV_FILE 로 직접 지정할 수도 있다:
#   1) ~/.config/swiftregistry/prod.env   ← 이게 있으면 **sudo 없이** 배포된다(권장)
#   2) /etc/swiftregistry/prod.env        ← root 소유. 이 경로를 쓸 때만 `sudo` 를 붙인다
# 어느 쪽이든 **0600(또는 0400)** 이어야 하고 소유자는 **root 또는 실행 사용자**여야 한다.
#
# 🔴 **1) 을 쓰면서 `sudo` 를 붙이지 말 것.** `sudo` 는 보통 `HOME` 을 `/root` 로 바꾸므로 이
# 스크립트가 `~/.config/...` 를 못 찾아 조용히 2) 로 폴백한다(엉뚱한 파일로 배포된다).
# `sudo -E` 등으로 `HOME` 이 보존되면 이번엔 소유자 검사가 막는다 — 실행자가 root(0)인데 파일은
# 일반 사용자 소유이기 때문이다. 어느 쪽이든 **의도한 파일로 배포되지 않는다.**
#
# 🔴 다만 이것이 막는 것은 **파일 읽기**까지다. 컨테이너가 뜨면 시크릿은 컨테이너 environment 에
# 실리고 Docker 소켓 접근 권한이 있는 누구나 `docker inspect` 로 평문을 본다 —
# **"러너 사용자는 시크릿을 읽을 수 없다"는 진술은 스택이 떠 있는 동안 거짓이다.**
# 상세와 배포 토폴로지 요건은 docker-compose.prod.yml 헤더 참고.

set -euo pipefail

# 🔴 **`die`·`log` 는 첫 호출보다 위에 정의한다.** 아래 경로 선택이 이미 `die` 를 부르는데
# 정의가 그 아래에 있으면 bash 가 동명 외부 명령을 찾다 실패해 **exit 127** 로 죽는다 —
# 내 오류 메시지는 나오지 않고, `bash -n` 도 이걸 잡지 못한다(문법은 유효하다).
die() { printf '\033[31mERROR\033[0m %s\n' "$1" >&2; exit 1; }
log() { printf '\033[1m%s\033[0m\n' "$1"; }

# 🔴 **`HOME` 이 없을 때 `/root` 로 추정하면 안 된다.** 정리된 환경(systemd 유닛·cron·
# `env -i` 호출)에서 비-root 계정이 실행하면 ①존재하지도 않고 탐색도 못 하는 `/root/...` 를
# 보게 되어 아래 조상 검사가 엉뚱한 이유로 중단되고, ②자식 프로세스에 넘기는 `HOME` 도 틀려
# `~/.docker/config.json` 같은 것을 놓친다. **계정에서 직접 구한다.**
_home="${HOME:-}"
if [ -z "$_home" ]; then
	_home="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6 || true)"
fi
if [ -z "$_home" ]; then
	# macOS 에는 getent 가 없다.
	_home="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p' || true)"
fi
# 홈은 **두 곳**에서 필요하다:
#   ① `~/.config/swiftregistry/prod.env` 의 존재 판정
#   ② docker CLI 가 읽는 `~/.docker/config.json` — 레지스트리 자격증명과 컨텍스트
# 확정하지 못했는데 `/root` 로 때우면 ①은 엉뚱한 경로를 판정하고 ②는 **조용히 자격증명을 놓친다**
# (프라이빗 레지스트리 pull 이 인증 없이 나가 실패한다). `PROD_ENV_FILE` 을 명시해도 ②는 그대로
# 남으므로, 명시 여부와 무관하게 여기서 멈춘다 — 이 환경은 `HOME` 을 직접 주면 해결된다.
[ -n "$_home" ] || die "홈 디렉터리를 확정할 수 없다(HOME 미설정이고 getent·dscl 도 실패). /root 로 대체하지 않는다 — docker 가 ~/.docker/config.json 을 읽어야 하고, 남의 홈을 가리키면 자격증명을 조용히 놓친다. HOME 을 명시적으로 설정해 실행할 것 (예: HOME=/home/deploy ./scripts/deploy-prod.sh up)"

_user_env="$_home/.config/swiftregistry/prod.env"
_user_dir="$_home/.config/swiftregistry"
if [ -n "${PROD_ENV_FILE:-}" ]; then
	: # 명시 지정 존중 (홈은 위에서 이미 확정했다 — docker 가 필요로 하기 때문이다)
elif [ -e "$_user_env" ] || [ -L "$_user_env" ]; then
	# 🔴 `-r` 이 아니라 `-e`(+ `-L`) 다. 파일이 **있는데 못 읽는** 경우(실수로 root 소유로
	# 설치했거나 ACL 이 바뀐 경우)나 **끊어진 심볼릭 링크**여도 여기서 선택하고, 못 읽으면
	# 아래에서 이유를 밝히며 멈춘다. `-r` 이면 그런 상황에서 조용히 2) 로 폴백하는데, 그러면
	# **의도한 파일이 아니라 오래된 `/etc/...` 로 배포**되면서 아무 경고도 나오지 않는다.
	PROD_ENV_FILE="$_user_env"
else
	# 🔴 **판정 불가는 "없음"이 아니다.** 경로 위 디렉터리에 탐색(x) 권한이 없으면 파일이 있어도
	# `-e` 가 false 를 돌려준다 — 그대로 폴백하면 조용히 다른 환경으로 배포된다. 모르면 멈춘다.
	#
	# 🔴 **검사는 위에서 아래로 해야 한다.** `test` 는 ENOENT(정말 없음)와 EACCES(권한 때문에
	# 못 봄)를 구별해 주지 않는다 — 둘 다 그냥 false 다. 부모가 탐색 가능하다는 것을 **먼저**
	# 증명해 두어야 그 아래에서 나온 false 를 "정말 없음"으로 확정할 수 있다.
	#
	# 반대로 아래에서 위로 훑으면 상위가 막혔을 때 하위 검사가 전부 false 를 돌려주므로,
	# 어떤 술어를 쓰든(`-d`·`-e`·`-L`) 같은 구멍이 남는다. 심볼릭 링크가 도달 불가 대상을
	# 가리키는 경우가 그 예다.
	# 배열 대신 문자열로 순회한다 — `set -u` 에서 빈 배열 전개는 bash 4.4 미만(macOS 기본 3.2)
	# 에서 unbound variable 로 죽는다. `&&` 체인 대신 `if` 를 쓰는 것은 errexit 안전을 위해서다.
	_rest="${_user_dir#/}"
	_p=""
	while [ -n "$_rest" ]; do
		_seg="${_rest%%/*}"
		_p="$_p/$_seg"
		case "$_rest" in
			*/*) _rest="${_rest#*/}" ;;
			*) _rest="" ;;
		esac
		if [ ! -e "$_p" ] && [ ! -L "$_p" ]; then
			# 부모가 탐색 가능함을 이미 확인한 뒤이므로, 이 false 는 "정말 없음"으로 확정된다.
			break
		fi
		if [ -L "$_p" ] && [ ! -e "$_p" ]; then
			# 링크인데 대상을 stat 할 수 없다 — 끊어진 링크인지 도달 불가인지 구별할 수 없다.
			die "$_p 는 심볼릭 링크인데 대상을 확인할 수 없다(끊어졌거나 도달 불가). $_user_env 의 존재를 판정할 수 없어 중단한다 — 폴백하면 의도하지 않은 환경으로 배포된다"
		fi
		if [ ! -x "$_p" ]; then
			die "$_p 를 탐색할 수 없어 $_user_env 의 존재를 판정할 수 없다. 폴백하면 의도하지 않은 환경으로 배포될 수 있으므로 중단한다: chmod u+x $_p"
		fi
	done
	PROD_ENV_FILE=/etc/swiftregistry/prod.env
fi
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
CONTROLLER_SCRIPTS="$(cd "$(dirname "$0")" && pwd -P)"
REPO_ROOT="${DEPLOY_REPO_ROOT:-$(cd "$CONTROLLER_SCRIPTS/.." && pwd -P)}"

# 🔴 **상대 경로를 즉시 절대 경로로 고정한다.** 아래 존재·권한·소유자 검사는 **호출자의 현재
# 디렉터리** 기준으로 풀리는데, `run_compose` 는 `REPO_ROOT` 로 이동한 뒤 같은 문자열을
# `--env-file` 에 넘긴다 — 상대 경로면 **검사한 파일과 compose 가 읽는 파일이 서로 다르다.**
# 검사를 통과한 안전한 파일 대신 엉뚱한(혹은 없는) 파일로 배포되는 경로다.
case "$PROD_ENV_FILE" in
	/*) ;;
	*) PROD_ENV_FILE="$(cd "$(dirname "$PROD_ENV_FILE")" 2>/dev/null && pwd)/$(basename "$PROD_ENV_FILE")" || true ;;
esac

# 시크릿 파일 디렉터리(#320). 환경 파일 **옆**에 둔다 — 같은 소유자·같은 보호 경계다.
# compose 는 여기의 파일을 컨테이너에 `/run/secrets/*` 로 읽기 전용 마운트하고, `up` 이 기동 전에
# `secrets-init` 으로 환경 파일의 값을 이 파일들로 옮긴다(docker-compose.prod.yml 참고).
# 🔴 **위치를 바꿀 수 없다**(호출자의 `SECRETS_DIR` 은 무시한다). 이 스크립트는 그 디렉터리의 권한을
# 0700 으로 바꾸고 안의 파일을 지우므로, 임의의 경로(`/tmp`, `/`)를 받으면 그 디렉터리를 망가뜨린다.
# 항상 환경 파일 옆의 전용 하위 디렉터리 `secrets` 만 쓴다.
# 🔴 **심볼릭 링크를 푼 실제 경로로 정한다.** 문자열로만 보면 `/tmp/prod -> <저장소>/.prod` 같은 링크를
# 거쳐 저장소 안에 쓰게 되는 경우를 아래의 «저장소 안» 검사가 놓친다.
_env_dir="$(cd -P "$(dirname "$PROD_ENV_FILE")" 2>/dev/null && pwd -P)" \
	|| die "환경 파일의 디렉터리를 확인할 수 없다: $PROD_ENV_FILE"
SECRETS_DIR="$_env_dir/secrets"
_repo_real="$(cd -P "$REPO_ROOT" && pwd -P)"
unset _env_dir
case "$SECRETS_DIR" in
	/*) ;;
	*) die "시크릿 디렉터리 경로를 정할 수 없다: $PROD_ENV_FILE" ;;
esac
# 🔴 **환경 파일이 저장소 안에 있으면 시크릿 파일도 저장소 안에 생긴다.** 그 디렉터리는 `.gitignore` 에도
# `.dockerignore` 에도 없으므로 `up --build` 의 빌드 컨텍스트에 평문이 들어가고 `git status` 에 커밋
# 후보로 뜬다. 환경 파일은 저장소 밖(`~/.config/swiftregistry/` 또는 `/etc/swiftregistry/`)에 둔다.
case "$SECRETS_DIR/" in
	"$_repo_real"/*) die "환경 파일이 저장소 안에 있다($PROD_ENV_FILE). 시크릿 파일이 빌드 컨텍스트와 작업 트리에 노출되므로 저장소 밖으로 옮길 것" ;;
esac

# 🔴 **절대경로 오버라이드를 존중한다.** `COMPOSE_FILE` 은 오버라이드용으로 노출돼 있고
# `docker compose -f` 는 절대경로를 받는데, 여기서 무조건 `REPO_ROOT` 를 앞에 붙이면
# `/repo//tmp/prod.yml` 같은 없는 경로가 되어 compose 가 돌기도 전에 죽는다.
# (`PROD_ENV_FILE` 은 같은 이유로 이미 절대/상대를 구분하는데 이쪽만 빠져 있었다.)
case "$COMPOSE_FILE" in
	/*) ;;
	*) COMPOSE_FILE="$REPO_ROOT/$COMPOSE_FILE" ;;
esac
[ -f "$COMPOSE_FILE" ] || die "$COMPOSE_FILE 을 찾을 수 없다 (REPO_ROOT=$REPO_ROOT)"
[ -f "$PROD_ENV_FILE" ] || die "$PROD_ENV_FILE 이 없거나 일반 파일이 아니다(끊어진 심볼릭 링크 포함). .env.prod.example 을 복사해 채울 것 — 다른 경로로 폴백하지 않는다"
[ -r "$PROD_ENV_FILE" ] || die "$PROD_ENV_FILE 이 있는데 읽을 수 없다(권한·소유자 확인). 다른 파일로 폴백하지 않는다 — 의도하지 않은 환경으로 배포되는 것을 막기 위해서다"

# 권한 확인 — 시크릿 파일이 느슨하면 배포를 막는다.
perm="$(stat -c '%a' "$PROD_ENV_FILE" 2>/dev/null || stat -f '%Lp' "$PROD_ENV_FILE" 2>/dev/null || echo "?")"
case "$perm" in
	600 | 400) ;;
	*) die "$PROD_ENV_FILE 권한이 $perm 이다. 0600 이어야 한다: chmod 600 $PROD_ENV_FILE (root 소유 파일이면 sudo 를 붙일 것)" ;;
esac

# 소유자는 **root 또는 이 스크립트를 실행하는 사용자**여야 한다. 제3의 계정 소유면 그 계정이
# 시크릿을 읽고 고칠 수 있으므로 거부한다.
#
# 🔴 **이전 판은 root 소유만 허용했는데, 그 검사는 실제로 아무것도 지키지 못했다.**
# 배포 사용자는 `docker` 그룹에 속해야 compose 를 돌릴 수 있고, **docker 그룹은 root 등가**다 —
# `docker run -v /:/host` 한 줄로 root 소유 0600 파일을 그대로 읽는다. 즉 "root 소유라서 배포
# 계정이 못 읽는다"는 전제가 성립하지 않았고, 남는 것은 **매 배포마다 sudo 를 요구하는 불편뿐**
# 이었다("변경 시마다 배포"를 자동화할 수 없게 만든다).
#
# 실제 노출은 파일 소유권이 아니라 **컨테이너 environment 평문**이다(위 헤더 참고). 그것을 닫는
# 것은 `*_FILE` 시크릿 규약이며 별도 이슈로 추적한다 — 소유권 검사로는 못 닫는다.
owner_uid="$(stat -c '%u' "$PROD_ENV_FILE" 2>/dev/null || stat -f '%u' "$PROD_ENV_FILE" 2>/dev/null || echo "?")"
me_uid="$(id -u)"
# 후속 명령 안내에 붙일 접두사 — root 소유 env 를 쓰는 구성에서만 sudo 가 필요하다.
_sudo_hint=""
[ "$owner_uid" = "0" ] && _sudo_hint="sudo "
case "$owner_uid" in
	0 | "$me_uid") ;;
	\?) die "$PROD_ENV_FILE 소유자를 확인할 수 없다" ;;
	*)
		# sudo 로 실행하면서 사용자 소유 파일을 가리킨 흔한 오용을 먼저 짚어준다.
		if [ -n "${SUDO_UID:-}" ] && [ "$owner_uid" = "$SUDO_UID" ]; then
			die "$PROD_ENV_FILE 는 당신($SUDO_UID) 소유인데 이 스크립트를 sudo(root)로 실행했다. **sudo 없이** 실행할 것 — 이 파일 경로는 sudo 가 필요 없다"
		fi
		die "$PROD_ENV_FILE 소유자 uid가 $owner_uid 다 — root(0) 도 실행 사용자($me_uid) 도 아니다. 제3의 계정이 시크릿을 읽을 수 있다: chown $me_uid $PROD_ENV_FILE"
		;;
esac

# 템플릿 자리표시자가 남아 있으면 배포를 막는다 — 빈 시크릿으로 뜨는 것보다 낫다.
if grep -Eq '^(POSTGRES_PASSWORD|MINIO_ROOT_USER|MINIO_ROOT_PASSWORD|S3_ACCESS_KEY_ID|S3_SECRET_ACCESS_KEY|TOKEN_HASH_PEPPER)=$' "$PROD_ENV_FILE"; then
	die "$PROD_ENV_FILE 에 값이 비어 있는 시크릿이 있다. 전부 생성해 채울 것"
fi

# 🔴 **빈 값만 막아서는 부족하다.** 템플릿 기본값 중에는 *채워져 있는데 런타임에 실패하는* 것이
# 있다 — `ACME_EMAIL=ops@example.com` 이 그렇다. `${VAR:?}` 는 비어 있지 않으니 통과하고
# `caddy validate` 는 CA 에 접속하지 않으므로, **배포는 성공한 것처럼 뜨고 인증서 발급만 조용히
# 실패**한다(스모크가 TLS 에서야 잡는다). RFC 2606 예약 도메인과 형식 오류를 여기서 거부한다.
# 🔴 **env 파일 값은 compose 와 **같은 규칙**으로 읽어야 한다.** 원시 `sed` 결과를 그대로 쓰면
# `MINIO_ROOT_USER=root # bootstrap` 과 `S3_ACCESS_KEY_ID=root` 가 **다른 값으로 보인다** —
# compose 는 인라인 주석을 떼어 두 컨테이너에 **같은 자격증명**을 주는데 검사만 통과한다.
# 규칙: 값이 따옴표로 시작하면 닫는 따옴표까지가 값이고(그 안의 `#` 는 리터럴), 아니면
# **공백 뒤의 `#`** 부터가 주석이다. 앞뒤 공백은 버린다.
env_value() {
	_ev_raw="$(sed -n "s/^$1=//p" "$PROD_ENV_FILE" | tail -1)"
	case "$_ev_raw" in
		\"*) _ev_raw="${_ev_raw#\"}"; _ev_raw="${_ev_raw%%\"*}" ;;
		\'*) _ev_raw="${_ev_raw#\'}"; _ev_raw="${_ev_raw%%\'*}" ;;
		*)   _ev_raw="$(printf '%s' "$_ev_raw" | sed 's/[[:space:]][[:space:]]*#.*$//')" ;;
	esac
	printf '%s' "$_ev_raw" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

# shortcut: split hosts remain isolated fixtures until #583/#585/#587 verify authentication, billing and rollback.
case "$(env_value HOST_MIGRATION_PROFILE)" in
	"" | disabled) ;;
	*) die "HOST_MIGRATION_PROFILE activation requires the #583/#585/#587 transition gates; only disabled is deployable now" ;;
esac

# 🔴 **MinIO 루트 자격증명과 API 자격증명이 같으면 안 된다.** 같으면 api 컨테이너가 **루트로**
# 인증하므로 `minio-init` 이 붙인 제한 정책(아티팩트 버킷 전용·삭제 불가)이 통째로 무의미해진다 —
# 컨테이너가 뚫렸을 때 불변이어야 할 아티팩트를 지우고 static 버킷까지 열 수 있다.
# `.env.prod.example` 이 이걸 경고하지만 **경고는 강제가 아니다.** 비어 있지 않은지만 보던 검사에
# 동일성 검사를 더한다.
_mru="$(env_value MINIO_ROOT_USER)"
_mrp="$(env_value MINIO_ROOT_PASSWORD)"
_sak="$(env_value S3_ACCESS_KEY_ID)"
_ssk="$(env_value S3_SECRET_ACCESS_KEY)"
[ "$_mru" != "$_sak" ] || die "MINIO_ROOT_USER 와 S3_ACCESS_KEY_ID 가 같다. api 가 MinIO 루트로 인증하게 되어 minio-init 의 제한 정책이 무의미해진다 — 아티팩트 삭제·교체와 static 버킷 접근이 열린다. 서로 다른 값으로 생성할 것"
[ "$_mrp" != "$_ssk" ] || die "MINIO_ROOT_PASSWORD 와 S3_SECRET_ACCESS_KEY 가 같다(위와 같은 이유). 서로 다른 값으로 생성할 것"
unset _mru _mrp _sak _ssk

acme_email="$(env_value ACME_EMAIL)"
# 🔴 **도메인은 대소문자를 구분하지 않는다.** 아래 패턴 매칭은 구분하므로 `ops@EXAMPLE.COM` 이
# 예약 도메인 분기를 그대로 지나 `*@*.*` 로 떨어져 **통과**한다 — 같은 예약 도메인인데 표기만
# 다른 것이고, 통과하면 이 가드가 막으려던 실패 모드(배포는 성공한 것처럼 뜨고 발급만 조용히
# 실패)가 그대로 일어난다. 로컬 파트는 대소문자를 구분할 수 있으므로(RFC 5321) **비교용 사본만**
# 소문자화하고 원본은 메시지·설정에 그대로 쓴다.
acme_email_lc="$(printf '%s' "$acme_email" | tr '[:upper:]' '[:lower:]')"
case "$acme_email_lc" in
	*@example.com | *@*.example.com \
	| *@example.org | *@*.example.org \
	| *@example.net | *@*.example.net \
	| *@*.example \
	| *@localhost | *@*.localhost | *@*.test | *@*.invalid)
		die "ACME_EMAIL=$acme_email 은 예약 도메인이라 Let's Encrypt 가 계정 등록을 거부한다(RFC 2606). 실제 수신 가능한 주소로 바꿀 것 — 인증서 만료 알림이 여기로 간다"
		;;
esac
# 🔴 **`*@*.*` 는 형식 검사가 아니다.** `foo@@swiftregistry.io`·`foo bar@swiftregistry.io` 처럼
# 명백히 잘못된 주소도 "@ 뒤에 점이 있다"는 조건만 만족하면 통과한다. 통과하면 이 가드가 막으려던
# 실패 모드(배포는 성공한 것처럼 뜨고 **발급만 조용히 실패**)가 그대로 일어난다.
# 완전한 RFC 5322 검증은 하지 않는다(정규식으로 될 일이 아니고 여기 목적도 아니다). 대신
# **ACME 계정 등록을 확실히 깨뜨리는 형태**를 거부한다: `@` 개수, 빈 로컬/도메인 파트, 공백·제어
# 문자, 점으로 시작·끝나는 도메인, 연속된 점, TLD 없음.
# 위 예약 도메인 목록에 `*@*.localhost` 를 추가한 것도 같은 이유다 — `ops@foo.localhost` 는
# 서브도메인이라 `*@localhost` 에 걸리지 않고 빠져나갔다.
case "$acme_email_lc" in
	*[!a-z0-9._%+-@]* ) die "ACME_EMAIL 에 이메일에 쓸 수 없는 문자가 있다(공백 포함?): '${acme_email}'" ;;
esac
acme_local="${acme_email_lc%@*}"
acme_domain="${acme_email_lc##*@}"
[ "$(printf '%s' "$acme_email_lc" | tr -cd '@' | wc -c | tr -d ' ')" = "1" ] \
	|| die "ACME_EMAIL 의 '@' 가 정확히 1개가 아니다: '${acme_email}'"
[ -n "$acme_local" ] || die "ACME_EMAIL 의 로컬 파트가 비었다: '${acme_email}'"
case "$acme_domain" in
	"" | .* | *. | *..* ) die "ACME_EMAIL 의 도메인이 잘못됐다: '${acme_email}'" ;;
	*.* ) ;;
	* ) die "ACME_EMAIL 도메인에 TLD 가 없다: '${acme_email}'" ;;
esac

cmd="${1:-}"
[ -n "$cmd" ] || die "명령이 필요하다: up | smoke | down | config | logs | ps | pull"
shift || true

# 🔴 **direnv 를 쓰는 저장소에서 특히 중요하다.** `direnv allow` 를 하면 `.envrc` 가
# `DATABASE_URL`·`S3_ENDPOINT`·`COMPOSE_PROJECT_NAME` 같은 **개발값을 셸에 export** 하고,
# compose 의 값 우선순위는 **셸 env > `--env-file`** 이라 그 개발값이 프로덕션 값을 조용히
# 덮어쓴다. (실제로 이 저장소에서 그 함정에 걸린 적이 있다 — 래퍼를 거치지 않고 `docker compose`
# 를 직접 부르면 그렇게 된다.) 아래 `env -i` 가 그 경로를 막는다.
# 검증: 셸에 `POSTGRES_PASSWORD`·`COMPOSE_PROJECT_NAME` 을 오염시킨 뒤 `config` 를 렌더해
# 오염값이 나타나지 않음을 확인했다.
#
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

# 🔴 `REDIRECT_HOSTS_HTTP` 를 **파생**시킨다. Caddyfile 이 별칭의 http 진입에서도 곧바로 301
# 하려면 사이트 주소마다 `http://` 스킴이 필요한데, `{$REDIRECT_HOSTS}` 는 한 덩어리로 치환돼
# 각 호스트에 접두사를 붙일 수 없다. 사람이 맞춰야 하는 두 번째 변수를 만들면 그 동기화 누락이
# 곧 "일부 별칭만 리다이렉트되는" 조용한 결함이 되므로, **한 곳에서 계산**한다.
# compose 의 값 우선순위는 셸 환경 > `--env-file` 이라 `env -i` 로 넘긴 이 값이 그대로 쓰인다.
load_redirect_hosts() {
	local redirect_hosts_raw _h
	redirect_hosts_raw="$(env_value REDIRECT_HOSTS)"
	REDIRECT_HOSTS_HTTP=""
	for _h in $redirect_hosts_raw; do
		REDIRECT_HOSTS_HTTP="${REDIRECT_HOSTS_HTTP}${REDIRECT_HOSTS_HTTP:+ }http://${_h}"
	done
	[ -n "$REDIRECT_HOSTS_HTTP" ]
}
load_redirect_hosts || die "$PROD_ENV_FILE 의 REDIRECT_HOSTS 가 비어 있다"

# 🔴 **데몬 선택 변수는 `env -i` 를 통과시킨다.** 러너 가드는 주변 환경에서 돌아
# `DOCKER_HOST`/`DOCKER_CONTEXT` 를 반영하는데, `env -i` 가 그것을 버리면 **가드가 검사한 데몬과
# 실제로 배포되는 데몬이 달라진다** — 운영자가 깨끗한 원격 데몬을 가리켜 가드를 통과시켰는데
# 스택은 기본(로컬) 데몬에 뜨고, 그 로컬 데몬이 바로 가드가 막으려던 러너 호스트일 수 있다.
# 그러면 프로덕션 시크릿이 평문으로 **정확히 피하려던 곳**에 올라간다.
#
# 이 변수들은 앱 설정이 아니라 **엔드포인트 선택**이므로 통과시켜도 `env -i` 의 목적
# (direnv 개발값 차단)을 해치지 않는다. 설정돼 있을 때만 넘긴다.
# 🔴 **디렉터리를 가리키는 변수는 여기서 절대화한다.** `run_compose` 는 `cd "$REPO_ROOT"` 를
# 한 뒤 docker 를 부르므로, 상대경로 `DOCKER_CONFIG=./dc` 는 **가드에서는 호출자 디렉터리,
# compose 에서는 REPO_ROOT** 기준으로 풀린다 — 가드가 원격 컨텍스트를 보고 통과시켜도 compose 는
# 다른(또는 없는) config 를 읽고 로컬 러너 데몬으로 떨어진다. 엔드포인트 일치 검사조차 양쪽이
# 같은 문자열을 받으므로 이 어긋남을 잡지 못한다(문자열은 같고 의미가 다르다).
for _v in DOCKER_CONFIG DOCKER_CERT_PATH; do
	eval "_cur=\${$_v:-}"
	if [ -n "$_cur" ]; then
		case "$_cur" in
			/*) ;;
			*) _abs="$(cd "$_cur" 2>/dev/null && pwd)" || die "$_v=$_cur 를 절대경로로 풀 수 없다(디렉터리가 아니거나 접근 불가)"
			   eval "$_v=\$_abs"; export "${_v?}" ;;
		esac
	fi
done
unset _v _cur _abs

# 🔴 **배열로 담는다 — `$(...)` 를 인용 없이 전개하면 값의 공백에서 쪼개진다.**
# `DOCKER_CONFIG=/Users/First Last/.docker` 같은 정상 값이 세 인자로 갈라져 `env` 가
# `Last/.docker` 를 실행할 명령으로 오인한다. 이 저장소에서 **같은 단어분리 결함이 세 번째**다
# (`REDIRECT_HOSTS` 의 `source`, `smoke` 의 `env $(printf ...)`, 그리고 여기).
# `SSH_AUTH_SOCK` 은 **선택 변수가 아니라 접근 변수**다 — `ssh://` 엔드포인트에서 키가 agent 에만
# 있으면 이게 없이는 데몬에 붙지 못한다. 그런데 엔드포인트 **일치 검사는 이걸 못 잡는다**:
# 양쪽이 같은 `ssh://...` 문자열로 해석되므로 비교는 통과하고, 실제 연결만 실패한다.
# → 아래 `verify_endpoint_reachable()` 가 **문자열이 아니라 연결로** 검증한다.
docker_endpoint_env=()
for _v in DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_TLS_VERIFY DOCKER_CERT_PATH DOCKER_API_VERSION SSH_AUTH_SOCK; do
	eval "_cur=\${$_v:-}"
	[ -n "$_cur" ] && docker_endpoint_env+=("$_v=$_cur")
done
unset _v _cur

# 🔴 **열거에 기대지 않고 실제로 대조한다.** 위 목록은 이미 두 번 불완전했다
# (`DOCKER_CONFIG` 를 빠뜨려 지적받았다) — 앞으로도 새 변수가 생기면 또 빠질 것이다.
# 그래서 **가드가 본 엔드포인트와 compose 가 쓸 엔드포인트를 실제로 비교**한다. 이 검사는
# 내가 어떤 변수를 잊었든 불일치를 잡아낸다.
current_docker_endpoint() {
	docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null \
		|| printf '%s' "${DOCKER_HOST:-unix:///var/run/docker.sock}"
}

_runtime_override=""
_runtime_sha=""
_runtime_recovered=false
_runtime_capture_attempted=false
_nonroot_dir="${NONROOT_TRANSITION_SNAPSHOT_DIR:-}"
_nonroot_started=false
# 업무 쓰기로 복원을 거부할 때 helper가 남기는 표지. 전환된 볼륨 위에 H1 이전 root 스택을 올리지 못하게 한다.
_nonroot_marker="$SECRETS_DIR/.nonroot-converted-unrestored"
run_nonroot() {
	env -i "${docker_endpoint_env[@]}" DOCKER_BIN="$DOCKER_BIN" PATH="$PATH" HOME="$_home" \
		python3 -I "$CONTROLLER_SCRIPTS/deploy-nonroot-transition.py" "$1" --execute --snapshot-dir "$_nonroot_dir" \
		--lock "$DEPLOY_LOCK_ID" --engine "$guard_id" --secrets-dir "$SECRETS_DIR"
}
# 옛 root 스택이 전환된 볼륨에 root 소유 파일을 만들지 않도록 기동보다 먼저 복원한다.
nonroot_restore_if_started() {
	"$_nonroot_started" || return 0
	run_nonroot restore
}

run_runtime_baseline() {
	env -i "${docker_endpoint_env[@]}" DOCKER_BIN="$DOCKER_BIN" PATH="$PATH" HOME="$_home" \
		python3 -I "$CONTROLLER_SCRIPTS/deploy-runtime-baseline.py" "$1" --directory "$SECRETS_DIR" \
		--lock "$DEPLOY_LOCK_ID" --engine "$guard_id" --commit "$_deploy_previous" ${_runtime_sha:+--sha "$_runtime_sha"}
}

run_compose() {
	# A sanitized PATH can select a different Docker installation from the guard.
	env -i "${docker_endpoint_env[@]}" \
		DOCKER_BIN="$DOCKER_BIN" \
		PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${DOCKER_DIR}" \
		HOME="$_home" \
		PROD_ENV_FILE="$PROD_ENV_FILE" \
		SECRETS_DIR="$SECRETS_DIR" \
		SECRET_FILE_POSTGRES_PASSWORD="${SECRET_FILE_POSTGRES_PASSWORD:-}" \
		SECRET_FILE_MINIO_ROOT_USER="${SECRET_FILE_MINIO_ROOT_USER:-}" \
		SECRET_FILE_MINIO_ROOT_PASSWORD="${SECRET_FILE_MINIO_ROOT_PASSWORD:-}" \
		SECRET_FILE_S3_ACCESS_KEY_ID="${SECRET_FILE_S3_ACCESS_KEY_ID:-}" \
		SECRET_FILE_S3_SECRET_ACCESS_KEY="${SECRET_FILE_S3_SECRET_ACCESS_KEY:-}" \
		SECRET_FILE_TOKEN_HASH_PEPPER="${SECRET_FILE_TOKEN_HASH_PEPPER:-}" \
		SECRET_FILE_TOSS_SECRET_KEY="${SECRET_FILE_TOSS_SECRET_KEY:-}" \
		SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY="${SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY:-}" \
		SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY="${SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY:-}" \
		SECRET_FILE_DATABASE_URL="${SECRET_FILE_DATABASE_URL:-}" \
		RUNTIME_OVERRIDE="$_runtime_override" \
		COMPOSE_FILE="$COMPOSE_FILE" \
		REPO_ROOT="$REPO_ROOT" \
		REDIRECT_HOSTS_HTTP="$REDIRECT_HOSTS_HTTP" \
		sh -euc '
			cd "$REPO_ROOT"
			if [ -n "$RUNTIME_OVERRIDE" ]; then
				exec "$DOCKER_BIN" compose --env-file "$PROD_ENV_FILE" -f "$COMPOSE_FILE" -f "$RUNTIME_OVERRIDE" "$@"
			fi
			exec "$DOCKER_BIN" compose --env-file "$PROD_ENV_FILE" -f "$COMPOSE_FILE" "$@"
		' sh "$@"
}

deploy_lock_matches() {
	[ "$(docker inspect --format '{{.Id}} {{.State.Running}}' "$DEPLOY_LOCK" 2>/dev/null || true)" = "$DEPLOY_LOCK_ID true" ]
}

write_deployed_paths() {
	_deployed_tmp="$(mktemp "$SECRETS_DIR/.deployed.XXXXXX")" || return 1
	if ! printf '%s\n' "$1" > "$_deployed_tmp" || ! mv -f "$_deployed_tmp" "$SECRETS_DIR/.deployed"; then
		rm -f "$_deployed_tmp"
		return 1
	fi
}

# Version files come from the approved restore procedure. Never derive a previous version from the live input.
deploy_env_digest() {
	python3 -I "$CONTROLLER_SCRIPTS/deploy-runtime-baseline.py" env-digest "$1" "$2" 2>/dev/null
}

verify_target_env() {
	[ -z "$_deploy_env_record" ] || [ "$(deploy_env_digest "$PROD_ENV_FILE" staged)" = "$_deploy_target_env_digest" ]
}

select_rollback_env() {
	[ -n "$_deploy_previous_env" ] || return 0
	if [ "$(deploy_env_digest "$_deploy_previous_env" staged)" != "$_deploy_previous_env_digest" ]; then
		printf '%s\n' 'ERROR: 이전 환경 버전의 파일 또는 해시를 확인할 수 없다 — 이전 스택을 기동하지 않는다' >&2
		return 1
	fi
	PROD_ENV_FILE="$_deploy_previous_env"
	load_redirect_hosts
}

# The checkpoint contains a commit, secret paths and, when configured, an environment version.
deploy_begin() {
	_deploy_dirty="$(git -C "$REPO_ROOT" status --porcelain=v1 --untracked-files=all)" || die "작업 트리 상태를 조회할 수 없다"
	[ -z "$_deploy_dirty" ] || die "작업 트리에 변경이 있어 배포하지 않는다"
	_deploy_record="$SECRETS_DIR/.deployment"
	if [ -e "$SECRETS_DIR/.deployed" ] || [ -L "$SECRETS_DIR/.deployed" ]; then
		[ -f "$SECRETS_DIR/.deployed" ] && [ ! -L "$SECRETS_DIR/.deployed" ] || die "시크릿 조합 기록이 일반 파일이 아니다"
	fi
	[ -f "$_deploy_record" ] && [ ! -L "$_deploy_record" ] || die "검증된 이전 배포 기록이 없다 — HEAD를 복구 지점으로 추정하지 않는다"
	_deploy_mode="$(stat -c '%a' "$_deploy_record" 2>/dev/null || stat -f '%Lp' "$_deploy_record")" || die "배포 기록 권한을 확인할 수 없다"
	case "$_deploy_mode" in 600 | 400) ;; *) die "배포 기록은 0600 또는 0400이어야 한다" ;; esac
	_deploy_owner="$(stat -c '%u' "$_deploy_record" 2>/dev/null || stat -f '%u' "$_deploy_record")" || die "배포 기록 소유자를 확인할 수 없다"
	case "$_deploy_owner" in 0 | "$me_uid") ;; *) die "배포 기록 소유자가 올바르지 않다" ;; esac
	local checkpoint_lines
	checkpoint_lines="$(wc -l < "$_deploy_record" | tr -d ' ')"
	_deploy_previous_env=""
	_deploy_env_record=""
	case "$checkpoint_lines" in
		9 | 12)
			local version_pattern='^env-v1 ([A-Za-z0-9_-]{1,128}) ([0-9a-f]{64})$'
			local target_version_pattern='^[A-Za-z0-9_-]{1,128}$'
			[[ "$(tail -n 1 "$_deploy_record")" =~ $version_pattern ]] || die "이전 환경 버전 기록이 잘못됐다"
			_deploy_previous_env="$SECRETS_DIR/.env-versions/${BASH_REMATCH[1]}"
			_deploy_previous_env_digest="${BASH_REMATCH[2]}"
			[[ "${PROD_ENV_VERSION:-}" =~ $target_version_pattern ]] || die "배포 대상 환경 버전을 지정해야 한다"
			_deploy_target_env="$SECRETS_DIR/.env-versions/$PROD_ENV_VERSION"
			_deploy_target_env_digest="$(deploy_env_digest "$_deploy_target_env" staged)" || die "대상 환경 버전 파일을 확인할 수 없다"
			[ "$(deploy_env_digest "$PROD_ENV_FILE" input)" = "$_deploy_target_env_digest" ] || die "대상 환경 버전과 입력 파일의 해시가 다르다"
			[ "$(deploy_env_digest "$_deploy_previous_env" staged)" = "$_deploy_previous_env_digest" ] || die "이전 환경 버전을 복원할 수 없다"
			_deploy_env_record="env-v1 $PROD_ENV_VERSION $_deploy_target_env_digest"
			PROD_ENV_FILE="$_deploy_target_env"
			checkpoint_lines=$((checkpoint_lines - 1))
			;;
		*)
			[ -z "${PROD_ENV_VERSION:-}" ] || die "이전 환경 버전이 검증된 배포 기록이 필요하다"
			;;
	esac
	case "$checkpoint_lines" in
		8) _deploy_names="postgres_password minio_root_user minio_root_password s3_access_key_id s3_secret_access_key token_hash_pepper database_url" ;;
		11) _deploy_names="postgres_password minio_root_user minio_root_password s3_access_key_id s3_secret_access_key token_hash_pepper database_url toss_secret_key toss_webhook_security_key billing_key_encryption_key" ;;
		*) die "이전 배포 기록 형식이 잘못됐다" ;;
	esac
	_deploy_previous="$(head -n 1 "$_deploy_record")"
	case "$_deploy_previous" in *[!0-9a-f]* | '') die "이전 배포 커밋이 잘못됐다" ;; esac
	[ "${#_deploy_previous}" = 40 ] || die "이전 배포 커밋 길이가 잘못됐다"
	git -C "$REPO_ROOT" cat-file -e "$_deploy_previous^{commit}" || die "이전 배포 커밋을 확인할 수 없다"
	_deploy_previous_paths="$(sed -n "2,${checkpoint_lines}p" "$_deploy_record")"
	_deploy_i=2
	for _deploy_name in $_deploy_names; do
		_deploy_file="$(sed -n "${_deploy_i}p" "$_deploy_record")"
		_deploy_suffix="${_deploy_file#"$SECRETS_DIR/$_deploy_name."}"
		[ "$_deploy_file" != "$_deploy_suffix" ] && [ "${#_deploy_suffix}" = 16 ] || die "이전 시크릿 경로가 잘못됐다"
		case "$_deploy_suffix" in *[!0-9a-f]*) die "이전 시크릿 개정판이 잘못됐다" ;; esac
		[ -f "$_deploy_file" ] && [ -s "$_deploy_file" ] && [ ! -L "$_deploy_file" ] || die "이전 시크릿 개정판을 복구할 수 없다"
		_deploy_mode="$(stat -c '%a' "$_deploy_file" 2>/dev/null || stat -f '%Lp' "$_deploy_file")" || die "이전 시크릿 권한을 확인할 수 없다"
		case "$_deploy_mode" in 444) ;; *) die "이전 시크릿 개정판은 비root 컨테이너가 읽을 수 있는 0444여야 한다" ;; esac
		_deploy_owner="$(stat -c '%u' "$_deploy_file" 2>/dev/null || stat -f '%u' "$_deploy_file")" || die "이전 시크릿 소유자를 확인할 수 없다"
		case "$_deploy_owner" in 0 | "$me_uid") ;; *) die "이전 시크릿 소유자가 올바르지 않다" ;; esac
		_deploy_i=$((_deploy_i + 1))
	done
	git -C "$REPO_ROOT" fetch origin --tags || die "배포 대상 ref를 갱신할 수 없다"
	if [ "$_deploy_target" = origin/main ]; then
		_deploy_ref=refs/remotes/origin/main
	else
		_deploy_ref="refs/tags/$_deploy_target"
		git check-ref-format "$_deploy_ref" || die "올바른 배포 태그가 아니다"
	fi
	_deploy_commit="$(git -C "$REPO_ROOT" rev-parse --verify "$_deploy_ref^{commit}")" || die "배포 대상 커밋을 확인할 수 없다"
	case "$_deploy_commit" in *[!0-9a-f]* | '') die "배포 대상 커밋이 잘못됐다" ;; esac
	[ "${#_deploy_commit}" = 40 ] || die "배포 대상 커밋 길이가 잘못됐다"
	_deploy_run="$(gh api --hostname github.com --paginate "repos/object-so/swiftregistry-io/actions/runs?head_sha=$_deploy_commit&event=push&branch=main&per_page=100" \
		--jq '.workflow_runs[] | select(.event == "push" and .head_branch == "main" and .path == ".github/workflows/ci.yml") | [.id, .run_attempt, .status, .conclusion, .head_sha] | @tsv' \
		| LC_ALL=C sort -k1,1nr | awk 'NR == 1 { print }')" || die "main push CI를 조회할 수 없다"
	read -r _deploy_run_id _deploy_attempt _deploy_run_status _deploy_run_result _deploy_run_sha <<EOF
$_deploy_run
EOF
	case "$_deploy_run_id:$_deploy_attempt" in *[!0-9:]* | : | *:) die "main push CI 실행 식별자가 없다" ;; esac
	[ "$_deploy_run_sha" = "$_deploy_commit" ] && [ "$_deploy_run_status:$_deploy_run_result" = completed:success ] || die "배포 대상의 main push CI가 성공하지 않았다"
	_deploy_ci="$(gh api --hostname github.com --paginate "repos/object-so/swiftregistry-io/actions/runs/$_deploy_run_id/attempts/$_deploy_attempt/jobs?per_page=100" \
		--jq '.jobs[] | select(.name == "ci-success") | [.id, .status, .conclusion] | @tsv' \
		| LC_ALL=C sort -k1,1nr | awk 'NR == 1 { print $2 " " $3 }')" || die "배포 대상 CI 체크를 조회할 수 없다"
	[ "$_deploy_ci" = 'completed success' ] || die "배포 대상의 ci-success가 성공하지 않았다"
	_deploy_checkpoint_id=""
	_deploy_stack_started=false
	trap 'deploy_finish "$?"' EXIT
	trap 'exit 130' INT
	trap 'exit 143' TERM HUP
	_runtime_capture_attempted=true
	_runtime_sha="$(run_runtime_baseline capture)" || die "실제 이전 이미지·볼륨 baseline을 확인할 수 없다"
	git -C "$REPO_ROOT" checkout --detach "$_deploy_commit" || die "배포 대상 체크아웃 실패"
	[ "$(git -C "$REPO_ROOT" rev-parse HEAD)" = "$_deploy_commit" ] || die "체크아웃이 배포 대상과 다르다"
}

# The first lease-enabled deployment must not start a lease-unaware worker over unfinished claims.
rollback_job_leases_clear() {
	"$_deploy_stack_started" || return 0
	local migration_list='server/Sources/RegistryCore/Migrations/RegistryPersistence.swift'
	local introduced='AddScheduledJobLease()'
	local status
	if ! git -C "$REPO_ROOT" cat-file -e "$_deploy_commit:$migration_list"; then return 1; fi
	if git -C "$REPO_ROOT" grep -Fq "$introduced" "$_deploy_commit" -- "$migration_list"; then
		:
	else
		status=$?
		if [ "$status" -eq 1 ]; then return 0; fi
		return 1
	fi
	if ! git -C "$REPO_ROOT" cat-file -e "$_deploy_previous:$migration_list"; then return 1; fi
	if git -C "$REPO_ROOT" grep -Fq "$introduced" "$_deploy_previous" -- "$migration_list"; then
		return 0
	else
		[ "$?" -eq 1 ] || return 1
	fi

	deploy_lock_matches && run_compose stop worker && deploy_lock_matches || return 1
	local running
	running="$(run_compose ps --status running -q worker)" || return 1
	[ -z "$running" ] || return 1
	status="$(run_compose exec -T postgres sh -ec '
		export PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=5000"
		exec psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -qtA -v ON_ERROR_STOP=1
	' 2>/dev/null <<'SQL'
SELECT to_regclass('public.job_runs') IS NULL AS missing \gset
\if :missing
SELECT 'unknown';
\else
SELECT count(*) = 2 AS ready, count(*) = 0 AS legacy
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'job_runs'
  AND column_name IN ('lease_id', 'lease_expires_at') \gset
\if :ready
SELECT CASE WHEN EXISTS (
	SELECT 1 FROM public.job_runs WHERE lease_id IS NOT NULL OR lease_expires_at IS NOT NULL
) THEN 'claim-present' ELSE 'clear' END;
\elif :legacy
SELECT 'legacy';
\else
SELECT 'unknown';
\endif
\endif
SQL
	)" || return 1
	[ "$status" = 'clear' ] || [ "$status" = 'legacy' ]
}

deploy_finish() {
	_deploy_status="$1"
	trap - EXIT INT TERM HUP
	# The renamed checkpoint inode is the commit point, even if a signal interrupted mv's return.
	_deploy_committed=false
	if [ -n "$_deploy_checkpoint_id" ] && [ "$(stat -c '%d:%i' "$_deploy_record" 2>/dev/null || stat -f '%d:%i' "$_deploy_record" 2>/dev/null || true)" = "$_deploy_checkpoint_id" ]; then
		_deploy_committed=true
	fi
	if ! "$_deploy_committed"; then
		_deploy_status=1
		# Never restore a stack after ownership of its lock has been lost.
		if [ -e "$_nonroot_marker" ]; then
			printf '%s\n' 'ERROR: 볼륨이 전환된 채 복원되지 않았다 — 이전 커밋으로 롤백하지 않는다. pipeline-tiers.md의 전진 복구 절차를 따를 것' >&2
		elif deploy_lock_matches && ! rollback_job_leases_clear; then
			printf '%s\n' 'ERROR: 미완료 작업 임대 또는 확인 실패 — 이전 워커를 다시 기동하지 않는다' >&2
		elif deploy_lock_matches; then
			log "배포 실패 — 기록된 이전 커밋과 시크릿으로 복구한다"
			if git -C "$REPO_ROOT" checkout --detach "$_deploy_previous" \
				&& deploy_lock_matches \
				&& [ "$(git -C "$REPO_ROOT" rev-parse HEAD)" = "$_deploy_previous" ]; then
				if "$_deploy_stack_started"; then
					_deploy_i=1
					for _deploy_var in SECRET_FILE_POSTGRES_PASSWORD SECRET_FILE_MINIO_ROOT_USER SECRET_FILE_MINIO_ROOT_PASSWORD SECRET_FILE_S3_ACCESS_KEY_ID SECRET_FILE_S3_SECRET_ACCESS_KEY SECRET_FILE_TOKEN_HASH_PEPPER SECRET_FILE_DATABASE_URL SECRET_FILE_TOSS_SECRET_KEY SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY; do
						printf -v "$_deploy_var" '%s' "$(printf '%s\n' "$_deploy_previous_paths" | sed -n "${_deploy_i}p")"
						_deploy_i=$((_deploy_i + 1))
					done
					for _deploy_var in SECRET_FILE_TOSS_SECRET_KEY SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY; do
						[ -n "${!_deploy_var}" ] || unset "$_deploy_var"
					done
					# The rollback must also replace mounts from the failed secret revision.
					# shellcheck disable=SC2086
					if select_rollback_env && deploy_lock_matches && nonroot_restore_if_started && deploy_lock_matches && run_runtime_baseline verify \
						&& _runtime_override="$SECRETS_DIR/.rollback-baseline-$DEPLOY_LOCK_ID.override.json" \
						&& select_rollback_env && deploy_lock_matches \
						&& run_compose up -d --wait --no-build --pull never $recreate_flag \
						&& deploy_lock_matches && run_compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile \
						&& select_rollback_env && deploy_lock_matches && PROD_ENV_FILE="$PROD_ENV_FILE" "$CONTROLLER_SCRIPTS/deploy-prod.sh" smoke \
						&& deploy_lock_matches && write_deployed_paths "$_deploy_previous_paths"; then
						_runtime_recovered=true
						log "이전 배포 복구 스모크 통과"
					else
						printf '%s\n' 'ERROR: 이전 배포 복구 검증 실패 — 수동 복구가 필요하다' >&2
					fi
				else
					log "사전 검사 실패 — 이전 커밋만 복원하고 실행 중인 스택은 재기동하지 않는다"
				fi
			else
				printf '%s\n' 'ERROR: 이전 커밋 체크아웃 실패 — 스택을 재기동하지 않았다' >&2
			fi
		else
			printf '%s\n' 'ERROR: 배포 잠금을 잃어 자동 복구하지 않았다' >&2
		fi
	fi
	if "$_deploy_committed"; then
		if "$_nonroot_started" && { ! deploy_lock_matches || ! run_nonroot commit; }; then
			printf '%s\n' 'ERROR: 전환 확정 표지를 쓰지 못했다 — 이 스냅샷으로 복원하지 말 것' >&2
			_deploy_status=1
		fi
		rm -f "$_nonroot_marker"
	fi
	if "$_runtime_capture_attempted" && [ -z "$_runtime_sha" ]; then
		printf 'ERROR: baseline capture completion indeterminate (lock %s); preserve and reconcile private ledger before retry\n' "$DEPLOY_LOCK_ID" >&2
	fi
	if [ -n "$_runtime_sha" ]; then
		if "$_deploy_committed" || "$_runtime_recovered" || ! "$_deploy_stack_started"; then
			if ! deploy_lock_matches || ! run_runtime_baseline cleanup; then
				printf 'ERROR: runtime baseline cleanup ownership unverified (lock %s); ledger retained\n' "$DEPLOY_LOCK_ID" >&2
				_deploy_status=1
			fi
		else
			printf 'ERROR: 자동 복구 미확인 — 원본 runtime baseline 보존 (lock %s)\n' "$DEPLOY_LOCK_ID" >&2
		fi
	fi
	if [ -n "${_deploy_tmp:-}" ]; then rm -f "$_deploy_tmp"; fi
	if ! docker rm -f "$DEPLOY_LOCK_ID" >/dev/null 2>&1; then
		printf '%s\n' 'ERROR: 배포 잠금 해제 실패 — 배포 기록을 유지하고 잠금 상태를 수동 확인해야 한다' >&2
		_deploy_status=1
	fi
	exit "$_deploy_status"
}

case "$cmd" in
	up | deploy)
		# 🔴 **기본이 재빌드다.** 이미지가 이미 있으면 compose 의 `up` 은 소스가 바뀌어도 그대로
		# 재사용한다 — pull 후 배포했는데 **성공 로그를 내면서 이전 릴리스를 계속 서빙**하는,
		# 가장 알아채기 어려운 종류의 실패다. 명시적으로 건너뛰려면 `--no-build` 를 준다.
		[ -z "$_nonroot_dir" ] || [ "$cmd" = deploy ] || die "NONROOT_TRANSITION_SNAPSHOT_DIR 는 정규 deploy 트랜잭션에서만 쓴다"
		if [ "$cmd" = deploy ]; then
			[ -n "${DEPLOY_REPO_ROOT:-}" ] || die "정규 배포는 checkout 밖에 설치한 controller launcher로 실행해야 한다"
			case "$CONTROLLER_SCRIPTS/" in "$_repo_real/"*) die "배포 controller가 checkout 안에 있다" ;; esac
			[ "$#" = 1 ] || die "사용법: $0 deploy <origin/main|tag>"
			_deploy_target="$1"
			shift
		fi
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
		# 빌드가 디스크를 채우면 스택을 바꾸는 도중에 실패한다(#541). 절차는 docs/operations/runbook.md.
		if [ -n "$build_flag" ]; then
			free_kb() { df -Pk / | awk 'NR == 2 { print $4 }'; }
			_free_kb="$(free_kb)"
			case "$_free_kb" in '' | *[!0-9]*) die "디스크 여유를 확인할 수 없다" ;; esac
			if [ "$_free_kb" -lt 15728640 ]; then
				# 공유 데몬이라 빌드 캐시만 회수한다. 이미지·볼륨·백업은 대상이 아니다.
				log "디스크 여유가 15GB 미만이다 — 빌드 캐시를 회수한다"
				docker builder prune -f >/dev/null || die "빌드 캐시 회수에 실패했다"
				_free_kb="$(free_kb)"
				[ "$_free_kb" -ge 15728640 ] 2>/dev/null || die "빌드 캐시 회수 뒤에도 디스크 여유가 15GB 미만이다 — 스택을 건드리지 않고 중단했다. 볼륨과 백업은 대상이 아니다"
			fi
		fi
		# 🔴 **기동 전에 Caddyfile 을 검증한다.** `up` 이 끝난 뒤 reload 에서야 실패를 발견하면
		# 이미 스택을 건드린 상태이고, 최초 배포라면 Caddy 가 기동조차 못 해 80/443 이 통째로
		# 죽는다. `run --rm --no-deps` 는 포트를 발행하지 않으므로 이미 돌고 있는 스택과
		# 충돌하지 않고, compose 서비스 정의를 그대로 써서 **실제 배포와 동일한 env·마운트**로
		# 검증한다.
		#
		# 이 검사가 실제로 잡아낸 사례: `ACME_CA=` 로 값을 비우면(정식 인증서 전환 절차로
		# 문서에 적혀 있었다) Caddy 의 `{$VAR:default}` 가 기본값을 쓰지 않고 빈 문자열을
		# 치환해 `acme_ca` 인자가 0개가 되어 파싱이 실패한다 — staging 단계는 통과하고
		# **정식 전환 시점에만** 터지는 종류의 결함이다.
		# 🔴 **같은 Docker 데몬에 GitHub Actions 러너가 있으면 기동을 막는다.**
		#
		# 컨테이너가 뜨면 시크릿은 컨테이너 environment 에 실리고, 데몬 접근 권한이 있는 누구나
		# `docker inspect` 로 평문을 읽는다(compose 로는 막을 수 없다 — 헤더 주석 참고).
		# 같은 데몬에서 임의 PR 의 CI 잡이 돌면 그 잡이 프로덕션 시크릿을 통째로 가져간다.
		#
		# 직전 라운드에서 이것을 "배포 토폴로지 요건" 으로 **문서화만** 했는데, 문서는 강제가
		# 아니다. 여기서 실제로 검사해 운영자가 배포 시점에 마주하게 만든다.
		#
		# 해제 조건: 러너에서 실행 가능한 워크플로를 **배포 전용으로 한정**했다면
		# `ACK_SHARED_DOCKER_DAEMON=1` 로 명시 확인한다. 이 변수는 `run_compose` 의 `env -i` 를
		# 타지 않으므로 스택에 새어 들어가지 않는다.
		# 🔴 **정확히 `1` 만 수용한다.** `[ -z ... ]` 로 "비어 있지 않으면 통과" 하면
		# `ACK_SHARED_DOCKER_DAEMON=0` 이나 `false` 도 **명시적 수용으로 읽혀** 러너 탐지를
		# 통째로 건너뛴다 — 거부하려고 쓴 값이 승인으로 동작하는, 최악의 방향 오류다.
		if [ "${ACK_SHARED_DOCKER_DAEMON:-}" != "1" ]; then
			# 🔴 컨테이너만 보면 **시점 검사**에 그친다. 컨테이너형 러너는 보통
			# `docker stop` → `docker rm -f` → `docker run` 으로 재생성되므로, 그 창에 배포하면
			# 컨테이너가 없어 통과하고 **직후 러너가 뜨는 순간 위험해진다** — 배포 시점의 우연한
			# 타이밍이 보안 경계를 정하게 된다.
			#
			# 그래서 **컨테이너(정지분 포함) + 이미지**를 함께 본다. 이미지는 컨테이너 재생성
			# 창에도 남아 있으므로 "이 호스트는 러너를 돌리는 호스트다"라는 사실을 안정적으로
			# 드러낸다. 러너를 완전히 걷어냈다면 이미지도 지웠을 것이다(`docker rmi`).
			#
			# ⚠️ 이것은 **탐지이지 강제가 아니다.** 배포 후에 러너를 새로 만드는 것을 이 스크립트가
			# 막을 수는 없다 — 진짜 강제는 러너에서 실행 가능한 워크플로를 배포 전용으로 한정하는
			# 것이고(#115 P3-7/P3-9), 근본 해결은 시크릿을 파일에서 읽는 것이다(#320).
			# `ACK_SHARED_DOCKER_DAEMON=1` 은 그 사실을 아는 상태에서의 **명시적 수용**을 뜻한다.
			# 🔴 **읽지 못하면 없는 것이 아니라 모르는 것이다.** `2>/dev/null | grep ... || true` 는
			# 데몬 일시 장애·권한 정책으로 조회가 **실패**한 경우까지 "인벤토리가 비었다"로 바꿔
			# 가드를 통과시킨다. 그 사이 데몬이 회복되면 러너가 있는 데몬에 프로덕션이 뜬다.
			# 보안 판정은 fail-closed 여야 하므로 조회 실패와 결과 없음을 구분한다.
			# (`grep` 의 exit 1 은 "일치 없음"이라 실패가 아니다 — docker 쪽 exit 만 본다.)
			ps_out="$(docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.State}}' 2>&1)" \
				|| die "러너 존재 여부를 판정할 수 없다(docker ps -a 실패): ${ps_out}. 조회 실패를 '러너 없음'으로 읽으면 러너와 같은 데몬에 프로덕션 시크릿을 올릴 수 있으므로 중단한다"
			img_out="$(docker images --format '{{.Repository}}:{{.Tag}}' 2>&1)" \
				|| die "러너 존재 여부를 판정할 수 없다(docker images 실패): ${img_out}. 위와 같은 이유로 중단한다"
			runner_c="$(printf '%s' "$ps_out" | grep -iE 'runner|actions-runner' || true)"
			runner_i="$(printf '%s' "$img_out" | grep -iE 'runner' || true)"
			runners="$(printf '%s\n%s' "$runner_c" "$runner_i" | grep -v '^$' || true)"
			if [ -n "$runners" ]; then
				printf '\033[31m발견된 러너 흔적(컨테이너·이미지):\033[0m\n%s\n' "$runners" >&2
				die "이 Docker 데몬은 GitHub Actions 러너를 돌리는(또는 돌린 적 있는) 호스트다. 이 데몬에서 도는 어떤 잡이든 \`docker inspect\` 로 프로덕션 시크릿(TOKEN_HASH_PEPPER·DB·S3·JWT·세션)을 읽을 수 있고, 러너 컨테이너가 지금 없어도 재생성되면 그 즉시 위험해진다. 러너에서 실행 가능한 워크플로를 배포 전용으로 한정했다면 ACK_SHARED_DOCKER_DAEMON=1 을 주고 다시 실행할 것(이건 탐지이지 강제가 아니다 — 근거는 이 스크립트 주석 참고)"
			fi
		else
			log "⚠️  ACK_SHARED_DOCKER_DAEMON: 공유 데몬 위험을 명시 수용했다(러너 워크플로가 배포 전용인지 확인할 것)"
		fi

		# 🔴 가드가 본 데몬과 compose 가 쓸 데몬이 같은지 **실제로 확인**한다. 다르면 가드가
		# 검사한 곳이 아닌 데가 배포 대상이므로, 러너 판정이 통째로 무의미해진다.
		# 🔴 **문자열이 아니라 데몬 ID 로, 해석이 아니라 실제 연결로 확인한다.**
		# 엔드포인트 URL 을 비교하면 두 부류를 놓친다: ①양쪽이 같은 `ssh://` 문자열로 해석되지만
		# `SSH_AUTH_SOCK` 이 없어 배포 쪽만 연결에 실패하는 경우 ②상대경로가 서로 다른 절대경로로
		# 풀려 같은 문자열이 다른 대상을 가리키는 경우. **연결해서 데몬 ID 를 받아 비교**하면
		# 내가 어떤 변수를 열거하지 못했든 불일치와 도달 불가가 모두 드러난다.
		guard_endpoint="$(current_docker_endpoint)"
		guard_id="$(docker info --format '{{.ID}}' 2>/dev/null || true)"
		[ -n "$guard_id" ] || die "러너 가드가 Docker 데몬에 연결하지 못했다($guard_endpoint). 데몬 상태를 확인할 것"
		if ! deploy_id="$(env -i "${docker_endpoint_env[@]}" \
			PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${DOCKER_DIR}" \
			HOME="$_home" \
			"$DOCKER_BIN" info --format '{{.ID}}' 2>&1)"; then
			die "배포 환경(env -i)에서 Docker 데몬에 연결할 수 없다: ${deploy_id}. 데몬에 **닿기 위해** 필요한 변수가 래퍼를 통과하지 못한 것이다(ssh:// 엔드포인트의 SSH_AUTH_SOCK, TLS 인증서 경로 등). 가드는 통과했으므로 이 상태로 진행하면 가드가 검사하지 않은 곳에 배포된다"
		fi
		if [ "$guard_id" != "$deploy_id" ]; then
			die "러너 가드와 배포가 서로 다른 Docker 데몬을 본다 — 가드=[$guard_id @ $guard_endpoint] 배포=[$deploy_id]. 엔드포인트 변수(DOCKER_HOST·DOCKER_CONTEXT·DOCKER_CONFIG 등)가 래퍼를 통과하지 못했거나 다르게 해석된 것이다. 가드 판정이 무의미해지므로 중단한다"
		fi
		log "Docker 데몬 일치 확인: $guard_endpoint (ID 대조 완료)"


		# 🔴 **시크릿 파일을 기동 전에 갱신한다**(#320). 장기 실행 컨테이너는 environment 가 아니라
		# 이 파일들에서 시크릿을 읽는다. 환경 파일의 값을 바꿨으면 여기서 파일이 따라 바뀐다.
		# 디렉터리는 0700 으로 만든다 — 파일 자체는 컨테이너의 비root 사용자가 읽도록 0444 이므로
		# 호스트에서의 보호는 이 디렉터리 권한이 맡는다.
		# 🔴 **원격 Docker 데몬에서는 이 방식이 성립하지 않는다.** bind mount 는 **데몬 쪽** 경로에
		# 만들어지는데, 아래에서 디렉터리를 만들고 지문을 계산하는 것은 **이 스크립트가 도는 쪽**이다.
		# 원격이면 `secrets-init` 은 저쪽에 쓰고 여기서는 파일을 못 찾거나, 우연히 같은 경로에 있는
		# 엉뚱한 파일로 지문을 낸다. 지원하는 척하지 않고 막는다 — 배포 호스트에서 직접 실행할 것.
		# 🔴 **userns-remap 이 켜진 데몬은 지원하지 않는다.** 그 데몬에서는 컨테이너의 root 가 호스트의
		# 다른 UID 로 바뀌어, 배포 사용자 소유의 0700 디렉터리에 `secrets-init` 이 들어가지 못한다.
		# 디렉터리를 그 UID 에 열어 주는 것은 호스트마다 다른 설정이라 여기서 추측하지 않는다 —
		# 모호하게 실패하는 대신 이유를 말하고 멈춘다.
		case "$(docker info --format '{{json .SecurityOptions}}' 2>/dev/null || true)" in
			*userns*) die "이 Docker 데몬은 userns-remap 을 쓴다. 시크릿 파일 준비 단계(#320)가 그 구성을 지원하지 않는다 — 운영 문서를 보고 remap 대상 UID 에 시크릿 디렉터리 접근을 준 뒤 이 검사를 조정할 것" ;;
		esac
		_ep="$(current_docker_endpoint)"
		case "$_ep" in
			unix://*) ;;
			*) die "원격 Docker 데몬($_ep)으로는 배포할 수 없다. 시크릿 파일을 데몬과 같은 호스트에 만들어야 한다(#320) — 배포 호스트에 접속해 거기서 이 스크립트를 실행할 것" ;;
		esac
		unset _ep
		log "시크릿 파일 갱신 ($SECRETS_DIR)"
		# 🔴 **만드는 순간부터 0700 이어야 한다**(만든 뒤 chmod 하면 그 사이에 열려 있다).
		# 심볼릭 링크면 거부한다 — 링크가 가리키는 엉뚱한 곳에 시크릿을 쓰게 된다.
		[ ! -L "$SECRETS_DIR" ] || die "시크릿 디렉터리가 심볼릭 링크다: $SECRETS_DIR"
		( umask 077 && mkdir -p "$SECRETS_DIR" ) || die "시크릿 디렉터리를 만들 수 없다: $SECRETS_DIR"
		chmod 0700 "$SECRETS_DIR" || die "시크릿 디렉터리 권한을 0700 으로 바꿀 수 없다: $SECRETS_DIR"
		# 이미 있던 디렉터리라면 소유자를 확인한다 — 다른 계정 소유면 그 계정이 권한을 되돌릴 수 있다.
		_sd_uid="$(stat -c '%u' "$SECRETS_DIR" 2>/dev/null || stat -f '%u' "$SECRETS_DIR" 2>/dev/null || true)"
		case "$_sd_uid" in
			0 | "$(id -u)") ;;
			*) die "시크릿 디렉터리 소유자(uid=${_sd_uid:-알 수 없음})가 root 도 실행 사용자도 아니다: $SECRETS_DIR" ;;
		esac
		# 🔴 **시크릿 파일은 «개정판»으로 공개한다 — 제자리에서 덮어쓰지 않는다.** 떠 있는 컨테이너는
		# 호스트 파일을 bind mount 로 보고 있어서, 같은 경로를 덮어쓰면 **배포가 실패하거나 빌드가
		# 도는 동안 재시작한 컨테이너가 새 값을 읽는다** — minio-init 은 아직 안 돌았는데 api 만 새
		# S3 키로 뜨는 식의 반쯤 적용된 회전이 된다. 그래서:
		#   1) `secrets-init` 은 준비 디렉터리(`.staging`)에만 쓴다.
		#   2) 파일마다 내용 지문을 구해 `<이름>.<지문>` 으로 옮긴다(이미 있으면 그대로 쓴다).
		#   3) 그 경로를 compose 에 넘긴다 — 경로가 바뀐 시크릿을 쓰는 서비스만 다시 만들어진다.
		#   4) `up` 이 성공한 뒤에 쓰이지 않는 옛 개정판을 지운다.
		# 🔴 **배포는 한 번에 하나만.** 두 `up` 이 겹치면 서로의 준비 디렉터리를 지우고 다시 만들어,
		# 한쪽이 다른 쪽의 자격증명을 공개하거나 섞인 조합으로 MinIO 사용자를 만들고 폐기할 수 있다.
		# 🔴 **잠금은 스택 단위이고, Docker 데몬 안의 «실행 중인 컨테이너»다.** compose 프로젝트 이름이
		# 고정이라(`swiftregistry-prod`) 환경 파일이 달라도 같은 컨테이너·볼륨을 건드린다 — 환경 파일 옆에
		# 두면 서로를 보지 못한다. `/tmp` 같은 공용 디렉터리에 두면 아무 계정이나 미리 만들어 배포를
		# 막을 수 있다. 컨테이너 이름은 데몬 안에서 유일하고(원자적), 만들 수 있는 것은 이 데몬에 접근할
		# 수 있는 계정뿐이다 — 배포할 수 있는 계정과 정확히 같은 집합이다.
		# 네트워크나 정지된 컨테이너는 `docker … prune` 이 지울 수 있지만 **실행 중인 컨테이너는 지우지
		# 않는다.** 그래서 잠금을 쥔 동안 잠들어 있는 컨테이너를 띄워 둔다. 이미지는 이 스택이 이미 쓰는
		# postgres 이미지를 compose 설정에서 읽어 쓴다(새 이미지를 끌어오지 않는다). 네트워크는 주지 않는다.
		# 비정상 종료로 남아도 6시간 뒤 스스로 끝나 사라진다(`--rm`).
		DEPLOY_LOCK="swiftregistry-prod-deploy-lock"
		_lock_image="$(run_compose config --images 2>/dev/null | grep -m1 '^postgres' || true)"
		[ -n "$_lock_image" ] || die "배포 잠금에 쓸 이미지를 compose 설정에서 찾지 못했다"
		DEPLOY_LOCK_ID="$(docker run -d --rm --name "$DEPLOY_LOCK" --network none --entrypoint sleep "$_lock_image" 21600 2>/dev/null)" \
			|| die "다른 배포가 진행 중이다(컨테이너 $DEPLOY_LOCK 이 있다). 진행 중인 배포가 없는데 남아 있다면 \`docker rm -f $DEPLOY_LOCK\` 으로 지우고 다시 실행할 것"
		[ -n "$DEPLOY_LOCK_ID" ] || die "배포 잠금의 ID 를 얻지 못했다"
		trap 'docker rm -f "$DEPLOY_LOCK_ID" >/dev/null 2>&1 || true' EXIT
		unset _lock_image
		# 스택을 건드리기 직전과 정리 직전에 «내 잠금이 아직 살아 있는지» 한 번 더 본다(누가 직접 지운 경우).
		deploy_lock_held() {
			deploy_lock_matches || die "배포 잠금이 사라졌거나 다른 배포의 것으로 바뀌었다. 다른 배포와 겹쳤을 수 있으므로 중단한다 — 상태를 확인하고 다시 실행할 것"
		}
		if [ "$cmd" = deploy ]; then
			deploy_begin
		elif [ -n "${PROD_ENV_VERSION:-}" ] || { [ -f "$SECRETS_DIR/.deployment" ] && grep -q '^env-v1 ' "$SECRETS_DIR/.deployment"; }; then
			die "환경 버전을 쓰는 배포는 deploy 명령으로만 기동할 수 있다"
		fi
		if [ -e "$_nonroot_marker" ]; then
			grep -q 'non-root 전환 필요' "$COMPOSE_FILE" \
				|| die "볼륨이 전환된 채 복원되지 않았다($_nonroot_marker). 소유권 검사가 있는 H1 이후 커밋만 기동한다 — pipeline-tiers.md의 전진 복구 절차를 따를 것"
		fi
		# 새 볼륨은 이미지의 root 소유 빈 디렉터리로 시작하므로 소유권 검사 전에 준비한다. 파일이 있으면 건드리지 않는다.
		if [ -z "$_nonroot_dir" ] && run_compose config --services 2>/dev/null | grep -qx caddy-volume-init; then
			run_compose run --rm --no-deps caddy-volume-init || die "Caddy 볼륨을 준비하지 못했다"
		fi
		log "Caddyfile 사전 검증"
		# 전환 전 볼륨은 entrypoint의 소유권 검사가 거부한다. 전환하는 배포만 검사를 우회해 root로 검증하며,
		# 이때 생긴 파일은 곧이어 스냅샷과 소유권 전환에 포함된다. 전환하지 않은 배포는 여기서 멈춘다.
		_validate_flags=""; _validate_cmd=caddy
		if [ -n "$_nonroot_dir" ]; then _validate_flags="--user 0:0 --entrypoint caddy"; _validate_cmd=""; fi
		# shellcheck disable=SC2086
		run_compose run --rm --no-deps $_validate_flags caddy \
			$_validate_cmd validate --config /etc/caddy/Caddyfile --adapter caddyfile \
			|| die "Caddyfile 검증 실패 — 스택을 건드리지 않고 중단했다. 위 에러와 $PROD_ENV_FILE 의 Caddy 관련 값(ACME_CA 를 빈 값으로 두지 않았는지)을 확인할 것"

		( umask 077 && rm -rf "$SECRETS_DIR/.staging" && mkdir "$SECRETS_DIR/.staging" ) \
			|| die "시크릿 준비 디렉터리를 만들 수 없다: $SECRETS_DIR/.staging"
		# 🔴 **이 스크립트와 Docker 데몬이 같은 파일 시스템을 보는지 왕복으로 확인한다.** 소켓이 `unix://`
		# 여도, 이 스크립트가 호스트 소켓을 마운트한 컨테이너 안에서 돌면 bind mount 는 **호스트 쪽**
		# 경로에 생긴다. 여기서 만든 표식을 `secrets-init` 이 보지 못하면 다른 파일 시스템이다.
		: > "$SECRETS_DIR/.staging/.here" || die "시크릿 준비 디렉터리에 쓸 수 없다: $SECRETS_DIR/.staging"
		run_compose run --rm --no-deps secrets-init \
			|| die "시크릿 파일 생성 실패 — 스택을 건드리지 않고 중단했다. $PROD_ENV_FILE 에 필요한 값이 모두 있는지 확인할 것"

		# 🔴 **지문은 경로에 들어가 `docker inspect` 로 보인다 — 맨 해시면 대입 검증기가 된다.** 다른 값을
		# 아는 사람이 약한 시크릿 하나를 오프라인으로 추측해 맞는지 확인할 수 있다. 그래서 **호스트에만
		# 있는 무작위 키**(`.rev_key`, 0600. 어떤 컨테이너에도 마운트하지 않는다)를 섞어 계산한다.
		# 키를 지우면 새로 만들어지고 모든 서비스가 한 번 다시 만들어질 뿐이다.
		_rk="$SECRETS_DIR/.rev_key"
		if [ ! -s "$_rk" ]; then
			( umask 077 && head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$_rk" ) \
				|| die "지문 키를 만들 수 없다: $_rk"
		fi
		chmod 0600 "$_rk" || die "지문 키 권한을 0600 으로 바꿀 수 없다: $_rk"
		[ "$(wc -c < "$_rk" | tr -d ' ')" -ge 64 ] || die "지문 키가 손상됐다(64자 미만): $_rk — 지우고 다시 실행할 것"
		_sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-64; }
		# 키와 내용을 **따로** 해시한 두 줄을 다시 해시한다 — 이어 붙이면 경계가 섞인다.
		secret_publish() {
			_src="$SECRETS_DIR/.staging/$1"
			[ -s "$_src" ] || die "시크릿 파일이 준비되지 않았다: $1"
			_fp="$( { _sha < "$_rk" && _sha < "$_src"; } | _sha)"
			[ "${#_fp}" -eq 64 ] || die "시크릿 지문을 계산하지 못했다(sha256sum·shasum 이 없다)"
			_dst="$SECRETS_DIR/$1.$(printf '%.16s' "$_fp")"
			# 🔴 **이미 있는 개정판도 방금 만든 파일로 바꿔 끼운다**(이름 바꾸기 한 번, 원자적).
			#   · 이름이 있다고 내용이 맞는 것은 아니다 — 잘렸거나 다른 내용으로 바뀐 파일을 그대로 쓰면
			#     모든 소비자가 망가진 값으로 뜨고, 다시 배포해도 고쳐지지 않는다.
			#   · 방금 만든 파일만이 이번 실행에서 올바른 권한과 SELinux 라벨(`:z` 마운트)을 받았다.
			#     옛 파일을 재사용하면 라벨이 틀린 채로 남을 수 있다.
			# 떠 있는 컨테이너는 옛 inode 를 계속 보므로 영향이 없고, 내용이 같으면 경로도 같아
			# 다시 만들어지지도 않는다.
			if [ -e "$_dst" ] && ! cmp -s "$_src" "$_dst"; then
				echo "  ! 시크릿 개정판 $1 의 내용이 지문과 달라 다시 썼다" >&2
			fi
			mv -f "$_src" "$_dst" || die "시크릿 개정판을 공개할 수 없다: $1"
			printf '%s' "$_dst"
		}
		for _billing_name in toss_secret_key toss_webhook_security_key billing_key_encryption_key; do
			_billing_value="$(env_value "$(printf '%s' "$_billing_name" | tr '[:lower:]' '[:upper:]')")"
			if [ -z "$_billing_value" ]; then
				[ "$(env_value BILLING_ENABLED)" != true ] || die "결제 시크릿이 없다: $_billing_name"
				_billing_value=disabled
			fi
			(umask 077; printf '%s' "$_billing_value" > "$SECRETS_DIR/.staging/$_billing_name") || exit 1
			chmod 0444 "$SECRETS_DIR/.staging/$_billing_name" || exit 1
		done
		unset _billing_value
		SECRET_FILE_POSTGRES_PASSWORD="$(secret_publish postgres_password)" || exit 1
		SECRET_FILE_MINIO_ROOT_USER="$(secret_publish minio_root_user)" || exit 1
		SECRET_FILE_MINIO_ROOT_PASSWORD="$(secret_publish minio_root_password)" || exit 1
		SECRET_FILE_S3_ACCESS_KEY_ID="$(secret_publish s3_access_key_id)" || exit 1
		SECRET_FILE_S3_SECRET_ACCESS_KEY="$(secret_publish s3_secret_access_key)" || exit 1
		SECRET_FILE_TOKEN_HASH_PEPPER="$(secret_publish token_hash_pepper)" || exit 1
		SECRET_FILE_TOSS_SECRET_KEY="$(secret_publish toss_secret_key)" || exit 1
		SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY="$(secret_publish toss_webhook_security_key)" || exit 1
		SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY="$(secret_publish billing_key_encryption_key)" || exit 1
		SECRET_FILE_DATABASE_URL="$(secret_publish database_url)" || exit 1
		rm -rf "$SECRETS_DIR/.staging"
		# 🔴 **시크릿이 바뀐 배포는 전체 스택이어야 한다.** `up --no-deps api` 처럼 일부만 올리면 api 는
		# 새 S3 키로 뜨는데 그 키를 MinIO 에 만드는 `minio-init` 은 돌지 않아, 멀쩡하던 api 를 인증
		# 실패하는 것으로 바꿔 놓는다.
		# «바뀌었다»의 기준은 **마지막으로 성공한 전체 배포**다(`.deployed` 에 그때의 개정판 경로를 적어
		# 둔다). 방금 파일을 새로 만들었는지로 판단하면, 거부당한 뒤 같은 명령을 다시 실행했을 때
		# 개정판이 이미 있어서 통과해 버린다.
		_now="$(printf '%s\n' "$SECRET_FILE_POSTGRES_PASSWORD" "$SECRET_FILE_MINIO_ROOT_USER" "$SECRET_FILE_MINIO_ROOT_PASSWORD" \
			"$SECRET_FILE_S3_ACCESS_KEY_ID" "$SECRET_FILE_S3_SECRET_ACCESS_KEY" "$SECRET_FILE_TOKEN_HASH_PEPPER" "$SECRET_FILE_DATABASE_URL" "$SECRET_FILE_TOSS_SECRET_KEY" "$SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY" "$SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY")"
		if [ "$cmd" = deploy ] && [ "$_deploy_commit" != "$_deploy_previous" ] && [ "$_now" != "$_deploy_previous_paths" ] && ! { [ "$(env_value BILLING_ENABLED)" != true ] && [ "$(printf '%s\n' "$_deploy_previous_paths" | wc -l | tr -d ' ')" = 7 ] && [ "$(printf '%s\n' "$_now" | head -n 7)" = "$_deploy_previous_paths" ]; }; then
			die "코드 변경과 시크릿 회전을 한 배포에 섞지 않는다 — 기존 커밋에서 시크릿만 먼저 회전할 것"
		fi
		if [ -n "${rest# }" ] && [ "$(cat "$SECRETS_DIR/.deployed" 2>/dev/null || true)" != "$_now" ]; then
			die "시크릿이 마지막 전체 배포와 다른데 부분 배포를 요청했다(추가 인자:${rest}). 바뀐 값을 만드는 서비스와 쓰는 서비스가 함께 올라가야 하므로, 인자 없이 \`$0 up\` 으로 전체를 배포할 것"
		fi
		unset _sd_uid
		recreate_flag=""
		if [ "$cmd" = deploy ]; then
			[ "$_now" = "$_deploy_previous_paths" ] || recreate_flag="--force-recreate"
		elif [ "$(cat "$SECRETS_DIR/.deployed" 2>/dev/null || true)" != "$_now" ]; then
			recreate_flag="--force-recreate"
		fi
		# Compose may retain a file-secret mount when only its top-level source changes.

		deploy_lock_held
		log "프로덕션 스택 기동 ($COMPOSE_FILE, env=$PROD_ENV_FILE, build=${build_flag:-skip})"
		# --wait 로 healthcheck 통과까지 기다린다 — "떴다"가 아니라 "준비됐다"를 확인한다.
		# shellcheck disable=SC2086
		# 🔴 **`up` 이 실패하면 비밀번호 회전 함정을 먼저 짚어준다.** postgres 이미지는
		# `POSTGRES_PASSWORD` 를 pgdata 초기화 시 1회만 쓰므로, 이미 초기화된 볼륨에서 이 값만
		# 바꾸면 DB 안의 역할은 그대로인데 migrate·api 는 새 값으로 붙으려 한다. `pg_isready` 는
		# 비밀번호를 보지 않아 **healthcheck 는 초록인데 앱만 인증 실패**로 죽는 — 원인을 찾기
		# 가장 어려운 형태다. 볼륨이 이미 있을 때만 안내한다(최초 배포에는 해당 없는 이야기다).
		if [ "$cmd" = deploy ]; then
			verify_target_env || die "대상 환경 버전이 바뀌었다"
			run_compose config --format json | run_runtime_baseline target || die "대상 Compose가 원본 데이터 볼륨 연결을 보존하지 않는다"
			deploy_lock_held
			if [ -n "$_nonroot_dir" ]; then
				# 쓰기 중단 구간에서 pull이 일어나지 않도록 MinIO 이미지가 이미 있는지 먼저 본다.
				_minio_image="$(run_compose config --format json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["services"]["minio"]["image"])')" \
					|| die "대상 Compose에서 MinIO 이미지를 읽지 못했다"
				docker image inspect "$_minio_image" >/dev/null 2>&1 \
					|| die "MinIO 이미지가 호스트에 없다($_minio_image) — 소비자 pull 절차로 먼저 받을 것. 스택을 건드리지 않았다"
				# 서버 빌드가 쓰기 중단 시간에 들어가지 않도록 먼저 끝낸다. 이어지는 up --build는 캐시를 재사용한다.
				run_compose build || die "이미지 빌드 실패 — 볼륨과 스택을 건드리지 않았다"
			fi
			_deploy_stack_started=true
			if [ -n "$_nonroot_dir" ]; then
				_nonroot_started=true
				log "MinIO·Caddy 볼륨 non-root 전환(쓰기 중단 → 스냅샷 → 소유권 전환)"
				run_nonroot transition || die "non-root 볼륨 전환 실패 — 스냅샷을 복원하고 이전 스택으로 복구한다"
				deploy_lock_held
			fi
		fi
		if ! run_compose up -d --wait $build_flag $recreate_flag $rest; then
			if run_compose ps -q postgres >/dev/null 2>&1 \
				&& run_compose logs --no-color --tail 200 postgres api migrate 2>/dev/null \
				   | grep -qiE 'password authentication failed|FATAL:.*authenticat'; then
				printf '\n  \033[33m!\033[0m \033[1mDB 인증 실패로 보인다 — POSTGRES_PASSWORD 를 바꾼 적이 있나?\033[0m\n' >&2
				printf '    postgres 이미지는 이 값을 pgdata 초기화 시 **1회만** 쓴다. 이미 초기화된 볼륨에서는\n' >&2
				printf '    파일만 바꿔도 DB 안의 역할 비밀번호는 그대로다. 회전은 **DB 를 먼저** 바꿔야 한다:\n' >&2
				# 🔴 형식 문자열은 작은따옴표라 변수가 확장되지 않는다 — 반드시 인자로 넘긴다.
				printf '      1) %s%s exec postgres psql -U <user> -c "ALTER ROLE \\"<user>\\" WITH PASSWORD %s<new>%s"\n' "$_sudo_hint" "$0" "'" "'" >&2
				printf '      2) 그다음 %s 의 값을 <new> 로 바꾸고 다시 up\n' "$PROD_ENV_FILE" >&2
				printf '    (자세한 절차는 .env.prod.example 의 POSTGRES_PASSWORD 주석)\n\n' >&2
			fi
			die "스택 기동에 실패했다. 위 로그를 확인할 것"
		fi

		# 🔴 Caddyfile 은 bind mount(디렉터리 — 파일 하나를 마운트하면 교체된 파일이 보이지 않는다.
		# docker-compose.prod.yml 의 주석 참고)라 내용만 바뀌면 compose 가 컨테이너를 재생성하지 않고,
		# Caddy 는 파일을 감시하지 않는다 — 즉 라우팅·TLS·보안 헤더 수정이 **조용히 누락**된다.
		# 무중단 reload 로 확실히 반영한다(방금 재생성된 경우엔 같은 설정이라 no-op).
		#
		# 🔴 실패를 **삼키지 않는다.** reload 가 새 설정을 거부하면 Caddy 는 옛 설정으로 계속
		# 돌고 `up --wait` 은 그 상태를 healthy 로 관측한다 — `|| log` 로 넘기면 배포가
		# "성공"으로 보고되면서 실제로는 의도한 설정이 적용되지 않은 채 서비스된다.
		deploy_lock_held
		log "Caddy 설정 리로드(bind-mount 변경 반영)"
		run_compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile \
			|| die "caddy reload 실패 — 새 설정이 거부됐고 Caddy 는 이전 설정으로 서비스 중이다. 배포를 성공으로 보고하지 않는다. \`$0 logs caddy\` 로 원인을 확인할 것"

		# 🔴 안내 문구의 `sudo` 유무는 **어느 env 파일을 썼는지**에 달렸다. root 소유 파일
		# (`/etc/...`)을 썼다면 다음 명령도 sudo 가 필요하고, 사용자 소유면 붙이면 오히려 깨진다.
		# 기동에 성공했으므로 더 쓰이지 않는 옛 시크릿 개정판을 지운다(실패했다면 위에서 이미 멈췄고,
		# 떠 있는 컨테이너가 보는 옛 파일은 그대로 남아 있다).
		#
		# 🔴 **전체 스택을 올린 경우에만 지운다.** `up api` 처럼 서비스를 골랐거나 `--no-recreate` 같은
		# 인자를 넘겼으면 다시 만들어지지 않은 컨테이너가 옛 개정판을 계속 보고 있을 수 있다 —
		# 그 파일을 지우면 그 컨테이너는 다음 재시작에서 마운트할 원본을 잃는다.
		# 🔴 **이 스크립트가 만든 이름만 지운다**(`<10개 이름>.<16자 지문>`). `SECRETS_DIR` 을 다른 파일이
		# 있는 디렉터리로 지정했더라도 그 파일들은 건드리지 않는다.
		if [ "$cmd" = deploy ]; then
			deploy_lock_held
			verify_target_env || die "대상 환경 버전이 바뀌었다"
			PROD_ENV_FILE="$PROD_ENV_FILE" "$CONTROLLER_SCRIPTS/deploy-prod.sh" smoke || die "스모크 실패"
			verify_target_env || die "대상 환경 버전이 바뀌었다"
			deploy_lock_held
			_deploy_tmp="$(mktemp "$SECRETS_DIR/.deployment.XXXXXX")" || die "배포 기록 임시 파일을 만들 수 없다"
			chmod 0600 "$_deploy_tmp"
			printf '%s\n' "$_deploy_commit" "$_now" > "$_deploy_tmp" || die "배포 기록을 쓸 수 없다"
			if [ -n "$_deploy_env_record" ]; then
				printf '%s\n' "$_deploy_env_record" >> "$_deploy_tmp" || die "환경 버전을 기록할 수 없다"
			fi
		fi
		deploy_lock_held
		if [ -z "${rest# }" ]; then
			# 전체 배포가 성공했다 — 이 개정판 조합을 «배포된 것»으로 기록한다(부분 배포 판정의 기준).
			write_deployed_paths "$_now" || die "시크릿 조합 기록을 쓸 수 없다"
			if [ "$cmd" = deploy ]; then
				_deploy_checkpoint_id="$(stat -c '%d:%i' "$_deploy_tmp" 2>/dev/null || stat -f '%d:%i' "$_deploy_tmp")" || die "배포 기록 식별자를 확인할 수 없다"
				mv -f "$_deploy_tmp" "$_deploy_record" || die "배포 기록을 확정할 수 없다"
			fi
			# 미해결 원장이 가리키는 옛 개정판은 수동 복구 근거다. `deploy` 는 자기 원장만 있으므로 해당하지 않는다.
			_unreconciled=0
			if [ "$cmd" != deploy ]; then
				for _f in "$SECRETS_DIR"/.rollback-baseline-*; do
					[ -e "$_f" ] || [ -L "$_f" ] || continue
					_unreconciled=1
				done
			fi
			if [ "$_unreconciled" -eq 1 ]; then
				log "옛 시크릿 개정판은 지우지 않았다(미해결 rollback baseline 원장이 남아 있다)"
			else
				for _n in postgres_password minio_root_user minio_root_password s3_access_key_id s3_secret_access_key token_hash_pepper database_url toss_secret_key toss_webhook_security_key billing_key_encryption_key; do
					for _f in "$SECRETS_DIR/$_n".[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]; do
						[ -f "$_f" ] || continue
						case "$_f" in
							"$SECRET_FILE_POSTGRES_PASSWORD" | "$SECRET_FILE_MINIO_ROOT_USER" | "$SECRET_FILE_MINIO_ROOT_PASSWORD" \
								| "$SECRET_FILE_S3_ACCESS_KEY_ID" | "$SECRET_FILE_S3_SECRET_ACCESS_KEY" | "$SECRET_FILE_TOKEN_HASH_PEPPER" \
								| "$SECRET_FILE_DATABASE_URL" | "$SECRET_FILE_TOSS_SECRET_KEY" | "$SECRET_FILE_TOSS_WEBHOOK_SECURITY_KEY" | "$SECRET_FILE_BILLING_KEY_ENCRYPTION_KEY" ) ;;
							*) rm -f "$_f" ;;
						esac
					done
				done
			fi
		else
			log "옛 시크릿 개정판은 지우지 않았다(부분 배포 — 다시 만들어지지 않은 컨테이너가 쓰고 있을 수 있다)"
		fi
		unset _f _n _now _unreconciled

		log "기동 완료. 스모크 테스트: ${_sudo_hint}$0 smoke"
		;;
	smoke)
		# 🔴 스모크를 여기서 돌린다. `env -i` 가 프로덕션 값을 compose 자식 프로세스에만 가두므로,
		# 셸에서 맨손으로 `./scripts/smoke-prod.sh` 를 부르면 호스트명을 **하나도 받지 못하고**
		# 기본 프로덕션 호스트로 폴백한다 — 스테이징이나 커스텀 호스트 배포에서 엉뚱한 대상을
		# 검사하게 된다. 환경 파일에서 호스트 관련 값만 뽑아 명시적으로 넘긴다.
		#
		# 🔴 값을 **셸 워드 스플리팅으로 조립하지 않는다.** `REDIRECT_HOSTS` 는 공백 구분
		# 목록이라(`"www.x.io x.net www.x.net"`) 인용 없이 펼치면 `env` 가 두 번째 호스트를
		# 실행할 명령으로 오인하고(`env: can't execute 'x.net'`) 나머지 변수는 스크립트에
		# 아예 전달되지 않는다. 이 스크립트가 env 파일을 `source` 하지 않는 이유와 정확히
		# 같은 함정이므로, 키별로 값을 그대로 떼어내 배열로 넘긴다.
		[ -x "$CONTROLLER_SCRIPTS/smoke-prod.sh" ] || die "scripts/smoke-prod.sh 를 실행할 수 없다"
		smoke_env=()
		for k in PUBLIC_HOST APP_HOST REGISTRY_HOST ARTIFACT_HOST S3_BUCKET_ARTIFACTS REDIRECT_HOSTS NEXT_PUBLIC_DEFAULT_LOCALE; do
			# compose 와 **같은 규칙**으로 읽는다. 원시 `sed` 로 읽으면
			# `PUBLIC_HOST=prod.example # canonical` 이 주석째로 스모크에 전달되고,
			# 따옴표 뒤에 주석이 붙은 형태도 벗겨지지 않는다.
			# (`env_value` 를 만들어 5곳에 적용하면서 이 6번째를 빠뜨렸다.)
			v="$(env_value "$k")"
			[ -n "$v" ] || continue
			smoke_env+=("${k}=${v}")
		done
		[ "${#smoke_env[@]}" -gt 0 ] || die "$PROD_ENV_FILE 에서 호스트명을 찾지 못했다"

		# 🔴 staging CA 로 배포한 상태면 인증서를 브라우저·curl 이 신뢰하지 않으므로, 스모크의
		# 모든 HTTP 검사가 TLS 에서 먼저 죽는다. 환경 파일의 `ACME_CA` 로 판별해 자동으로
		# 허용 플래그를 켠다 — 운영자가 매번 기억해야 하는 것을 줄인다. 정식 CA 면 켜지 않으므로,
		# 정식 전환 후 발급이 실패해 staging 인증서가 남아 있으면 스모크가 그것을 잡아낸다.
		acme_ca="$(env_value ACME_CA)"
		case "$acme_ca" in
			*staging*)
				log "⚠️  staging CA 배포 감지 — 인증서 검증을 우회한다(ALLOW_STAGING_CERT=1). 정식 전환 후에는 이 경고가 사라져야 한다"
				smoke_env+=("ALLOW_STAGING_CERT=1")
				;;
			*)
				# 🔴 **명시적으로 비운다.** 아래 `env -i` 가 이미 상속을 끊지만, 이 한 줄이 의도를
				# 코드로 남긴다 — 정식 CA 배포에서는 어떤 경로로도 우회가 켜지면 안 된다.
				smoke_env+=("ALLOW_STAGING_CERT=")
				;;
		esac

		# 🔴 **`env -i` 로 호출자 환경을 끊는다.** 이 래퍼의 존재 이유가 `env -i` 격리인데
		# 스모크 경로만 그것을 하지 않으면, 운영자 셸에 남은 값이 그대로 새어 들어간다.
		#
		# 구체적 사고: staging 통과 후 셸에 `ALLOW_STAGING_CERT=1` 이 export 된 채로 정식 CA 로
		# 전환하면, 그 값이 상속되어 `curl -k` 가 켜지고 **여전히 staging 인증서를 서빙 중인 상태를
		# "의도적 허용" 으로 통과**시킨다 — 정확히 그 상황을 잡으라고 넣은 발급자 검사가 무력화된다.
		# `PUBLIC_HOST`·`MIN_CERT_DAYS`·`CURL_TIMEOUT` 등 다른 값도 같은 방식으로 샌다.
		#
		# smoke-prod.sh 는 curl·openssl·timeout·date·sed 를 쓰므로 PATH 와 HOME 만 남긴다.
		# 🔴 `env -i` 의 고정 PATH 는 Homebrew 접두사(`/opt/homebrew/bin`)를 포함하지 않는다.
		# macOS 에서 `gtimeout` 이 거기 있으므로, **격리 이전에** 절대경로로 찾아 명시적으로
		# 넘긴다 — 그러지 않으면 스모크가 탐지에 실패해 `openssl s_client` 무제한 대기 폴백으로
		# 떨어지고, 타임아웃 방어가 조용히 사라진다. PATH 를 넓히는 대신 필요한 것만 전달한다.
		tmo="$(command -v timeout || command -v gtimeout || true)"
		[ -n "$tmo" ] && smoke_env+=("TIMEOUT_BIN=$tmo")

		log "스모크 테스트 실행(환경 파일의 호스트명 사용)"
		env -i \
			PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
			HOME="$_home" \
			"${smoke_env[@]}" "$CONTROLLER_SCRIPTS/smoke-prod.sh" "$@"
		;;
	down)
		# 🔴 볼륨 삭제 플래그를 **거부**한다. 통과시키면 pgdata/miniodata/caddydata 가 사라져
		# 각각 DB 손실·아티팩트 손실·인증서 재발급(ACME 주당 5회 한도 소모)을 뜻한다.
		# 주석으로 "지우지 않는다"고 적어두고 인자를 그대로 넘기면 약속이 지켜지지 않는다.
		# 🔴 값 형태까지 전부 거부한다. 정확 문자열 비교(`-v`/`--volumes`)만 하면 Docker 가
		# 동등하게 받는 `--volumes=true` 형태가 그대로 통과해 볼륨이 삭제된다.
		for a in "$@"; do
			case "$a" in
				-v | -v=* | --volumes | --volumes=*)
					die "이 래퍼는 볼륨 삭제를 허용하지 않는다($a). 정말 필요하면 백업 후 각 볼륨을 개별로 직접 지울 것"
					;;
			esac
		done
		log "프로덕션 스택 중지 (볼륨은 보존)"
		run_compose down "$@"
		;;
	config)
		# 🔴 `docker compose config` 는 보간된 environment 를 **전부** 출력한다 —
		# `POSTGRES_PASSWORD`·MinIO/S3 자격증명·`TOKEN_HASH_PEPPER`·JWT·세션 시크릿이 모두 찍힌다.
		# 운영자 점검용으로 광고하면서 시크릿을 stdout(그리고 스크롤백·CI 로그)에 흘리면 안 되므로
		# 시크릿류 키의 값을 마스킹한다. 원본이 필요하면 환경 파일을 직접 볼 것.
		run_compose config | sed -E \
			-e 's/^([[:space:]]*)(POSTGRES_PASSWORD|MINIO_ROOT_USER|MINIO_ROOT_PASSWORD|S3_ACCESS_KEY_ID|S3_SECRET_ACCESS_KEY|TOKEN_HASH_PEPPER|JWT_SIGNING_SECRET|SESSION_SECRET|S_[A-Z0-9_]+):.*/\1\2: "***REDACTED***"/' \
			-e 's#(postgres://[^:]+:)[^@]+@#\1***REDACTED***@#g'
		;;
	pull)
		# 🔴 `docker compose pull` 을 그대로 넘기면 **빌드 전용 이미지까지 레지스트리에서
		# 받으려 한다.** `migrate`·`api`·`worker`·`web` 은 이 저장소에서 빌드하는
		# `swiftregistry-*:prod` 태그라 어떤 레지스트리에도 없고, 조회가 실패하면서 명령 전체가
		# 죽어 실제로 필요한 베이스 이미지 갱신까지 막힌다.
		# 인자를 직접 준 경우엔 운영자 의도를 존중해 그대로 넘긴다.
		if [ "$#" -gt 0 ]; then
			run_compose pull "$@"
		else
			run_compose pull caddy postgres redis minio minio-init
		fi
		;;
	exec)
		# 🔴 **문서가 부르는 명령은 실제로 있어야 한다.** `.env.prod.example` 의 비밀번호 회전
		# 절차가 `deploy-prod.sh exec postgres psql ...` 을 지시하는데 이 분기가 없어
		# "unknown command" 로 죽었다 — 안내를 구현하면서 **안내가 가리키는 명령**을 빠뜨렸다.
		# `-T` 는 붙이지 않는다(회전 절차는 대화형 psql 도 쓸 수 있어야 한다).
		[ "$#" -gt 0 ] || die "exec 에 서비스명과 명령이 필요하다 (예: exec postgres psql -U <user>)"
		run_compose exec "$@"
		;;
	logs | ps)
		run_compose "$cmd" "$@"
		;;
	*)
		die "알 수 없는 명령: $cmd (up | smoke | down | config | logs | ps | pull)"
		;;
esac
