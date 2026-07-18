#!/usr/bin/env bash
# jaemyeong/swiftregistry-io 전용 self-hosted 러너를 (재)기동한다.
#
# 등록 토큰은 매 실행 시 `gh api`(이미 인증된 로컬 gh CLI)로 새로 발급한다 — 장기
# PAT/크리덴셜을 컨테이너나 파일에 저장하지 않는다(등록 토큰은 ~1시간 후 만료, 러너
# 등록·해제에만 쓰이고 저장소 쓰기 권한은 없다). 이미 같은 이름의 러너가 등록돼 있으면
# --replace 로 대체 등록된다(runner-entrypoint.sh).
#
# 사용법: infra/docker/runner-start.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

GH_OWNER="jaemyeong"
GH_REPO="swiftregistry-io"
RUNNER_NAME="${RUNNER_NAME:-swiftregistry-runner-1}"
IMAGE_TAG="swiftregistry-runner:latest"
CONTAINER_NAME="swiftregistry-runner"

echo "[1/4] 이미지 빌드..."
docker build -f infra/docker/runner.Dockerfile -t "${IMAGE_TAG}" .

echo "[2/4] 등록 토큰 발급..."
RUNNER_TOKEN="$(gh api -X POST "repos/${GH_OWNER}/${GH_REPO}/actions/runners/registration-token" --jq .token)"

# 토큰을 컨테이너 환경변수(-e)로 넣지 않는다(Codex 지적) — docker socket 접근권이 있는
# *모든* 프로세스(마운트된 소켓을 통해 같은 저장소 PR의 job 코드도 포함)가
# `docker inspect swiftregistry-runner`로 컨테이너 설정(Config.Env)을 그대로 읽어
# ~1시간 유효한 등록 토큰을 훔쳐 위장 러너를 등록할 수 있었다. 대신 임시 **디렉터리**를
# 만들어 그 안에 토큰 파일을 넣고 디렉터리째 바인드 마운트한다 — docker inspect는 마운트
# "경로"만 보여줄 뿐 파일 "내용"은 노출하지 않는다. entrypoint가 등록 완료 직후 이 파일을
# 삭제한다(호스트 원본도 함께 삭제됨 — bind mount는 동일 inode). **개별 파일을 직접
# 마운트하면 안 된다** — 그 파일 자체가 마운트 포인트가 되어 컨테이너 내부에서
# unlink하면 "Device or resource busy"로 거부된다(실측 확인) — 디렉터리를 마운트하고
# 그 안의 파일을 지우면 마운트 포인트(디렉터리)는 그대로 두고 안의 일반 파일만 정상
# 삭제된다.
TOKEN_DIR="$(mktemp -d)"
chmod 700 "${TOKEN_DIR}"
printf '%s' "${RUNNER_TOKEN}" > "${TOKEN_DIR}/token"
chmod 600 "${TOKEN_DIR}/token"
# 0700/0600인데 컨테이너 안 runner 계정(UID 1001)이 읽을 수 있는 이유(Codex가 UID
# 불일치를 우려해 지적) — Docker Desktop for Mac(이 문서화된 개발 환경)의 바인드 마운트는
# 호스트 UID를 그대로 노출하지 않고 마운트를 요청한 컨테이너 프로세스의 UID로 소유권을
# 매핑한다(실측 확인: `docker exec swiftregistry-runner stat`으로 이 디렉터리가 호스트
# UID 501이 아니라 runner:runner(1001)로 보임). 네이티브 Linux Docker(원격 데몬 등)로
# 옮기면 이 매핑이 없어 UID가 실제로 불일치할 수 있으니, 그 경우엔 재현 여부부터
# 재확인할 것 — 여기서 world-readable로 풀면 호스트 쪽 다른 로컬 사용자에게 토큰이
# 노출되는 더 나쁜 회귀가 된다.

DOCKER_SOCK_HOST="$(docker context inspect --format '{{.Endpoints.docker.Host}}' | sed 's#^unix://##')"

# 러너가 job/service 컨테이너를 띄울 때(container:/services:) 실제 docker 데몬(호스트)에게
# "이 경로를 마운트해줘"라고 요청하는데, 그 경로 *문자열*이 호스트 데몬이 실제로 아는
# 경로여야 한다(sibling-container/DooD 전형적 함정) — 우리 컨테이너 내부에서만 의미
# 있는 경로(예: /home/runner/...)를 매핑 대상으로 써 봐야 데몬은 그 경로를 모른다
# ("mounts denied"). _work뿐 아니라 러너 설치 디렉터리(externals 등)도 같은 요청 대상이
# 되므로, **러너 홈 전체**를 호스트의 실제 절대경로 문자열과 컨테이너 내부에서 동일하게
# 쓴다(자기 자신과 동일 경로로 바인드 마운트) — 이러면 러너가 데몬에 넘기는 모든 하위
# 경로 문자열이 호스트 관점에서도 진짜 존재하는 경로가 된다(runner-entrypoint.sh가
# 최초 기동 시 이미지에 시드된 러너를 이 경로로 복사한다).
RUNNER_HOME_DIR="${HOME}/.swiftregistry-runner-home"
mkdir -p "${RUNNER_HOME_DIR}"

echo "[3/4] 기존 컨테이너 정리(있으면)..."
# `docker rm -f`는 SIGKILL로 강제 제거한다(Codex 지적) — PID 1(entrypoint)이 SIGTERM을
# 아예 못 받아 cleanup 트랩이 run.sh에 종료 신호를 넘길 기회 자체가 없다. 그러면 방금
# 만든 "idle 상태에서 GitHub 세션을 정리할 시간을 번다"는 재시작 수정이 여기서는 전혀
# 작동 안 해 매번 stale session 상태로 재등록하게 된다 — 먼저 정상 종료(SIGTERM, entrypoint가
# run.sh 세션 정리를 기다림)를 시도하고, 그 다음에 컨테이너를 제거한다.
# docker stop 기본 타임아웃(Linux 10초)은 GitHub 세션 정리를 기다리기엔 짧을 수 있다
# (Codex 지적) — 넘기면 결국 SIGKILL로 강제종료돼 이 스텝 전체가 무의미해진다. 30초로
# 넉넉히 준다(job이 실행 중이 아닌 idle 러너 재시작 기준 — job 중단 문제는 별개 한계로
# entrypoint 쪽 주석에 문서화돼 있음).
docker stop -t 30 "${CONTAINER_NAME}" >/dev/null 2>&1 || true
docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

echo "[4/4] 러너 컨테이너 기동..."
docker run -d \
  --name "${CONTAINER_NAME}" \
  --restart unless-stopped \
  -v "${DOCKER_SOCK_HOST}:/var/run/docker.sock" \
  -v "${RUNNER_HOME_DIR}:${RUNNER_HOME_DIR}" \
  -v "${TOKEN_DIR}:/home/runner/.token-secret" \
  -e GH_OWNER="${GH_OWNER}" \
  -e GH_REPO="${GH_REPO}" \
  -e RUNNER_TOKEN_FILE=/home/runner/.token-secret/token \
  -e RUNNER_NAME="${RUNNER_NAME}" \
  -e RUNNER_HOME="${RUNNER_HOME_DIR}" \
  "${IMAGE_TAG}"

echo "기동 완료. 상태 확인: docker logs -f ${CONTAINER_NAME}"
echo "GitHub 등록 확인: gh api repos/${GH_OWNER}/${GH_REPO}/actions/runners --jq '.runners[] | {name, status, labels: [.labels[].name]}'"
