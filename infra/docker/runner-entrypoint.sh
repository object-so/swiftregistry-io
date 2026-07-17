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

# 등록 해제(cleanup)용으로 토큰을 셸 지역 변수에 별도 보관한다(export 안 함 → 자식
# 프로세스에 상속 안 됨). run_and_wait()가 job을 띄우기 직전에 원본 RUNNER_TOKEN 환경
# 변수는 unset한다(Codex 지적) — 그러지 않으면 같은 저장소의(Dependabot 포함) 어떤
# job 스텝이든 이 프로세스의 상속된 환경변수를 읽어 등록 토큰(~1시간 유효)을 훔쳐
# 자기 러너를 위장 등록할 수 있다. 재등록이 필요해지면(폴백) REMOVAL_TOKEN에서 복원한다.
REMOVAL_TOKEN="${RUNNER_TOKEN}"

register() {
  ./config.sh --unattended \
    --url "https://github.com/${GH_OWNER}/${GH_REPO}" \
    --token "${REMOVAL_TOKEN}" \
    --name "${RUNNER_NAME}" \
    --replace \
    ${RUNNER_LABELS:+--labels "${RUNNER_LABELS}"}
}

SHUTTING_DOWN=0
cleanup() {
  SHUTTING_DOWN=1
  echo "종료 신호 수신 — 러너 등록 해제 중..."
  ./config.sh remove --token "${REMOVAL_TOKEN}" || true
}
trap cleanup TERM INT

run_and_wait() {
  unset RUNNER_TOKEN
  ./run.sh &
  wait $!
}

# 이미 등록된 러너(.runner 파일 존재)면 재등록하지 않는다(Codex 지적) — 등록 토큰은
# ~1시간 후 만료되는데, `--restart unless-stopped`인 컨테이너가 호스트 재부팅 등으로
# 한참 뒤 자동 재시작되면 이 스크립트를 다시 실행한 게 아니라서 만료된 토큰 그대로
# config.sh를 또 돌리게 된다 — 그러면 재등록이 실패해 CI가 계속 오프라인으로 남는다.
if [ -f "${RUNNER_HOME}/.runner" ]; then
  echo "이미 등록된 러너 설정 발견 — 재등록 없이 재개 시도."
  # 단, GitHub는 14일 이상 오프라인인 러너를 서버 쪽에서 자동 삭제한다(Codex 지적) —
  # 그러면 로컬 .runner는 남아있어도 run.sh가 즉시 에러로 종료된다. 정상 종료 신호(위
  # cleanup)로 인한 종료가 아닌데 run.sh가 실패하면, 삭제된 등록으로 판단해 재등록 후
  # 다시 시도한다(무한 재시도 방지를 위해 이 폴백은 1회만).
  if ! run_and_wait && [ "${SHUTTING_DOWN}" != "1" ]; then
    echo "기존 등록이 유효하지 않은 것으로 보임(GitHub 쪽에서 삭제됐을 수 있음) — 재등록 후 재시도."
    rm -f "${RUNNER_HOME}/.runner"
    # 이 폴백에 도달했다는 것 자체가 러너가 오래 오프라인이었다는 신호라, 컨테이너
    # 시작 시 주입된 RUNNER_TOKEN(등록 토큰, ~1시간 유효)도 이미 만료됐을 가능성이
    # 높다(Codex 지적) — 컨테이너 내부에서 스스로 새 토큰을 발급하려면 장기 크리덴셜을
    # 넣어야 하는데, 그건 "장기 크리덴셜을 이미지/컨테이너에 안 굽는다"는 원칙과
    # 충돌한다. 대신 재등록이 실패하면(십중팔구 만료된 토큰 때문) 무한 재시작 루프로
    # 조용히 빠지는 대신 사람이 알아챌 명확한 안내를 남기고 종료한다.
    if ! register; then
      echo "::error::재등록 실패 — 등록 토큰이 만료됐을 가능성이 높습니다. 호스트에서 infra/docker/runner-start.sh를 다시 실행해 새 토큰으로 재기동하세요."
      exit 1
    fi
    run_and_wait
  fi
else
  register
  run_and_wait
fi
