#!/bin/bash
# jaemyeong/swiftregistry-io self-hosted 러너 엔트리포인트.
# RUNNER_TOKEN은 등록 시점에만 쓰는 단기 등록 토큰이다(장기 크리덴셜을 이미지/컨테이너에
# 굽지 않는다) — 호스트에서 매 기동 전
#   gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token
# 으로 새로 발급해 넘긴다(infra/docker/runner-start.sh 참고).
set -euo pipefail

: "${GH_OWNER:?GH_OWNER 필요}"
: "${GH_REPO:?GH_REPO 필요}"
: "${RUNNER_TOKEN:?RUNNER_TOKEN 필요 — gh api -X POST repos/\$GH_OWNER/\$GH_REPO/actions/runners/registration-token --jq .token 로 발급}"

: "${RUNNER_WORK_DIR:?RUNNER_WORK_DIR 필요 — 호스트의 실제 절대경로여야 한다(DooD 경로 일치용, runner-start.sh 참고)}"

RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
RUNNER_LABELS="${RUNNER_LABELS:-}"

cd /home/runner/actions-runner

# --work에 컨테이너 내부 상대경로(_work) 대신 호스트의 실제 절대경로 문자열을 그대로
# 쓴다 — job이 container:/services:를 쓸 때 러너가 "이 경로를 마운트해줘"라고 요청하는
# 대상은 우리 컨테이너가 아니라 호스트 docker 데몬이므로, 데몬이 실제로 아는 경로여야
# "mounts denied"가 안 난다(runner-start.sh가 이 경로를 호스트에도 동일 문자열로
# 바인드 마운트해 둔다).
./config.sh --unattended \
  --url "https://github.com/${GH_OWNER}/${GH_REPO}" \
  --token "${RUNNER_TOKEN}" \
  --name "${RUNNER_NAME}" \
  --work "${RUNNER_WORK_DIR}" \
  --replace \
  ${RUNNER_LABELS:+--labels "${RUNNER_LABELS}"}

cleanup() {
  echo "종료 신호 수신 — 러너 등록 해제 중..."
  ./config.sh remove --token "${RUNNER_TOKEN}" || true
}
trap cleanup TERM INT

./run.sh &
wait $!
