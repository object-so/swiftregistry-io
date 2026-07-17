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

: "${RUNNER_HOME:?RUNNER_HOME 필요 — 호스트의 실제 절대경로여야 한다(DooD 경로 일치용, runner-start.sh 참고)}"

RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
RUNNER_LABELS="${RUNNER_LABELS:-}"

# 러너 설치 전체(externals/bin/_work 등)를 컨테이너 내부 전용 경로(/home/runner/...)가
# 아니라 호스트의 실제 절대경로(RUNNER_HOME, runner-start.sh가 동일 문자열로 바인드
# 마운트해 둔다) 아래서 돌린다 — container:/services: job이 뜰 때 러너가 자기 설치
# 디렉터리(externals 등)까지 포함해 호스트 docker 데몬에 마운트을 요청하는데, 그 경로
# 문자열이 데몬(=호스트) 입장에서 실재해야 "mounts denied"가 안 난다. 시드(이미지에
# 미리 풀어둔 원본)를 최초 1회만 복사한다(이후 재기동은 이미 있으므로 skip).
if [ ! -x "${RUNNER_HOME}/config.sh" ]; then
  mkdir -p "${RUNNER_HOME}"
  cp -a /opt/runner-seed/. "${RUNNER_HOME}/"
fi
cd "${RUNNER_HOME}"

# 이미 등록된 러너(.runner 파일 존재)면 재등록하지 않는다(Codex 지적) — 등록 토큰은
# ~1시간 후 만료되는데, `--restart unless-stopped`인 컨테이너가 호스트 재부팅 등으로
# 한참 뒤 자동 재시작되면 이 스크립트를 다시 실행한 게 아니라서 만료된 토큰 그대로
# config.sh를 또 돌리게 된다 — 그러면 재등록이 실패해 CI가 계속 오프라인으로 남는다.
# 최초 1회만 등록하고, 그 다음 재기동부터는 이미 있는 설정으로 바로 run.sh를 돌린다.
if [ -f "${RUNNER_HOME}/.runner" ]; then
  echo "이미 등록된 러너 설정 발견 — 재등록 없이 재개."
else
  ./config.sh --unattended \
    --url "https://github.com/${GH_OWNER}/${GH_REPO}" \
    --token "${RUNNER_TOKEN}" \
    --name "${RUNNER_NAME}" \
    --replace \
    ${RUNNER_LABELS:+--labels "${RUNNER_LABELS}"}
fi

cleanup() {
  echo "종료 신호 수신 — 러너 등록 해제 중..."
  ./config.sh remove --token "${RUNNER_TOKEN}" || true
}
trap cleanup TERM INT

./run.sh &
wait $!
