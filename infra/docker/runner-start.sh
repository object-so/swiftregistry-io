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
docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

echo "[4/4] 러너 컨테이너 기동..."
docker run -d \
  --name "${CONTAINER_NAME}" \
  --restart unless-stopped \
  -v "${DOCKER_SOCK_HOST}:/var/run/docker.sock" \
  -v "${RUNNER_HOME_DIR}:${RUNNER_HOME_DIR}" \
  -e GH_OWNER="${GH_OWNER}" \
  -e GH_REPO="${GH_REPO}" \
  -e RUNNER_TOKEN="${RUNNER_TOKEN}" \
  -e RUNNER_NAME="${RUNNER_NAME}" \
  -e RUNNER_HOME="${RUNNER_HOME_DIR}" \
  "${IMAGE_TAG}"

echo "기동 완료. 상태 확인: docker logs -f ${CONTAINER_NAME}"
echo "GitHub 등록 확인: gh api repos/${GH_OWNER}/${GH_REPO}/actions/runners --jq '.runners[] | {name, status, labels: [.labels[].name]}'"
