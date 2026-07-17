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

RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
RUNNER_LABELS="${RUNNER_LABELS:-}"

cd /home/runner/actions-runner

./config.sh --unattended \
  --url "https://github.com/${GH_OWNER}/${GH_REPO}" \
  --token "${RUNNER_TOKEN}" \
  --name "${RUNNER_NAME}" \
  --work _work \
  --replace \
  ${RUNNER_LABELS:+--labels "${RUNNER_LABELS}"}

cleanup() {
  echo "종료 신호 수신 — 러너 등록 해제 중..."
  ./config.sh remove --token "${RUNNER_TOKEN}" || true
}
trap cleanup TERM INT

./run.sh &
wait $!
