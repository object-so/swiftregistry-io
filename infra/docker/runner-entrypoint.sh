#!/bin/bash
# jaemyeong/swiftregistry-io self-hosted 러너 엔트리포인트.
# 등록 토큰은 등록 시점에만 쓰는 단기 토큰이다(장기 크리덴셜을 이미지/컨테이너에
# 굽지 않는다) — 호스트에서 매 기동 전
#   gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token
# 으로 새로 발급해 넘긴다(infra/docker/runner-start.sh 참고). **환경변수(-e)가 아니라
# 파일 마운트로 전달한다**(Codex 지적) — env로 넣으면 docker socket 접근권이
# 있는 모든 프로세스(마운트된 소켓을 통해 같은 저장소 PR의 job 코드도 포함)가
# `docker inspect`로 컨테이너 설정(Config.Env)을 그대로 읽어 토큰을 훔칠 수 있다.
# 파일은 등록 완료 직후 삭제한다(호스트 원본도 함께 사라짐 — bind mount는 동일 inode).
set -euo pipefail

: "${GH_OWNER:?GH_OWNER 필요}"
: "${GH_REPO:?GH_REPO 필요}"
: "${RUNNER_TOKEN_FILE:?RUNNER_TOKEN_FILE 필요 — runner-start.sh가 마운트하는 등록 토큰 파일 경로}"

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

# 마운트된 파일에서 토큰을 읽어 셸 지역 변수(export 안 됨 → 자식 프로세스에 상속 안
# 됨)에 보관하고, 파일 자체는 즉시 삭제한다 — docker inspect가 보여줄 수 있는 건
# 마운트 "경로"뿐이니, 내용을 읽자마자 지우면 그 이후엔 아무도 못 읽는다. 재등록이
# 필요해지면(폴백) 이 REMOVAL_TOKEN에서 재사용한다.
# **파일이 없으면 조용히 건너뛴다(Codex 지적)** — 최초 등록 성공 시 이 파일을 곧바로
# 지우는데, `--restart unless-stopped` 컨테이너가 호스트 재부팅 등으로 나중에 자동
# 재시작되면(= runner-start.sh를 다시 실행한 게 아님) 이 파일이 이미 없다. 무조건
# cat하면 여기서 바로 죽어, 아래 ".runner 존재 → 토큰 없이 재개" 분기에 도달하지도
# 못하고 3라운드에서 만든 재시작 복원력이 무력화된다.
REMOVAL_TOKEN=""
if [ -f "${RUNNER_TOKEN_FILE}" ]; then
  REMOVAL_TOKEN="$(cat "${RUNNER_TOKEN_FILE}")"
  rm -f "${RUNNER_TOKEN_FILE}"
fi

register() {
  ./config.sh --unattended \
    --url "https://github.com/${GH_OWNER}/${GH_REPO}" \
    --token "${REMOVAL_TOKEN}" \
    --name "${RUNNER_NAME}" \
    --replace \
    ${RUNNER_LABELS:+--labels "${RUNNER_LABELS}"}
}

# `docker restart`/호스트 재부팅으로 컨테이너가 멈출 때도 SIGTERM이 온다 — 이전엔
# 여기서 매번 `config.sh remove`로 실제 등록을 해제해 로컬 .runner/.credentials까지
# 지워버렸다(실측 확인: docker restart 직후 재시작 시나리오가 "이미 등록됨" 분기를
# 못 타고 빈 REMOVAL_TOKEN으로 register()가 실패). `--restart unless-stopped`(일시
# 재시작 의도)와 "종료 시 등록 해제"(영구 제거 의도)는 근본적으로 충돌하고, 스크립트
# 입장에서 SIGTERM만으로는 이 둘을 구분할 수 없다 — 그래서 자동 등록 해제 자체를
# 하지 않는다. 컨테이너가 재시작되면 로컬 설정이 그대로 남아있어 재등록 없이 재개되고
# (위 .runner 분기), 정말로 완전히 안 쓰게 되면 GitHub가 14일 후 자동 정리한다(Codex
# 3라운드 지적과 동일 메커니즘 — 여기선 그걸 역이용해 안전망으로 삼는다).
#
# docker는 SIGTERM을 컨테이너의 PID 1(이 스크립트)에만 보내고, 자식 프로세스(run.sh)에는
# 자동으로 전달하지 않는다 — 트랩에서 명시적으로 run.sh에 SIGTERM을 넘겨줘야 Runner.Listener가
# GitHub 쪽 세션을 정리하기 시작한다. bash의 `wait`는 트랩된 신호를 받으면 자식 종료를
# 기다리지 않고 즉시 반환하므로(실측: 트랩 직후 wait가 143으로 즉시 리턴) kill -TERM만 보내고
# 기다리지 않으면 run.sh가 세션 정리를 끝내기도 전에 PID 네임스페이스 종료로 함께 죽어버린다
# — 이러면 "A session for this runner already exists" 충돌이 GitHub 쪽 자연 타임아웃까지
# (수분) 반복된다(수정 전 실측: docker restart 후 재접속까지 ~4분). 아래처럼 kill -TERM 이후
# 자식이 실제로 죽을 때까지 별도 루프로 기다리면 run.sh가 세션을 정리할 시간을 벌어, 재시작
# 직후 짧은(수십 초) "Conflict, retrying" 트랜지언트 후 자체 재접속 로직으로 빠르게 정착한다
# (수정 후 실측: ~30초). **단, job 실행 중에 재시작되면 그 job은 docker의 grace period(기본
# 10초) 만료 시 SIGKILL로 그대로 중단된다** — 이 대기 루프가 구제하는 건 idle 상태뿐이다.
SHUTTING_DOWN=0
RUN_PID=""
cleanup() {
  SHUTTING_DOWN=1
  if [ -n "${RUN_PID}" ]; then
    kill -TERM "${RUN_PID}" 2>/dev/null || true
  fi
}
trap cleanup TERM INT

run_and_wait() {
  ./run.sh &
  RUN_PID=$!
  # `wait`가 트랩된 신호로 143을 반환하면 `set -e`가 이 함수를 호출부와 무관하게
  # 즉시 종료시켜, 아래 "자식이 실제로 죽을 때까지 대기" 루프에 도달하지 못한다
  # (Codex 지적) — `wait ... || status=$?` 형태로 -e를 우회한다. `|| true`처럼 뒤에서
  # 그냥 무시하면 그 compound의 exit status가 0으로 덮여 실제 wait 종료 코드를 잃는다;
  # `|| status=$?`는 실패 시에만 우변이 실행되어 실제 코드를 그대로 담고, 우변(대입문)
  # 자체는 항상 성공이라 전체 compound가 -e를 트리거하지 않는다.
  local status=0
  wait "${RUN_PID}" 2>/dev/null || status=$?
  while kill -0 "${RUN_PID}" 2>/dev/null; do
    wait "${RUN_PID}" 2>/dev/null || status=$?
  done
  return "${status}"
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
    # `.runner`만 지우면 `.credentials`가 남아 config.sh가 "이미 설정됨"으로 오판해
    # actions/runner#3241과 동형의 실패를 낼 수 있다(Codex 지적) — 로컬 설정 파일
    # 전체를 지워야 진짜 깨끗한 재등록이 된다.
    rm -f "${RUNNER_HOME}/.runner" "${RUNNER_HOME}/.credentials" "${RUNNER_HOME}/.credentials_rsaparams" "${RUNNER_HOME}/.runner_migrated"
    # 이 폴백에 도달했다는 것 자체가 러너가 오래 오프라인이었다는 신호라, 컨테이너
    # 시작 시 마운트됐던 등록 토큰(REMOVAL_TOKEN, ~1시간 유효)도 이미 만료됐을
    # 가능성이 높다(Codex 지적) — 컨테이너 내부에서 스스로 새 토큰을 발급하려면 장기 크리덴셜을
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
