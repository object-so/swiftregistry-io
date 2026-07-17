# syntax=docker/dockerfile:1
# jaemyeong/swiftregistry-io 전용 self-hosted GitHub Actions 러너.
# GitHub-hosted 러너가 계정 빌링/스펜딩 리밋으로 막혀(2026-07-16) 대체로 도입한다.
#
# Linux 컨테이너로 띄우는 이유: ci.yml의 server job이 `container: swift:6.1` +
# `services: postgres/redis/minio`를 쓰는데, GitHub Actions의 job container/service
# container는 Linux 러너에서만 동작한다(macOS/Windows 러너 미지원). 이 Mac은 arm64라
# 호스트 네이티브로 러너를 띄우면 macOS가 되어 그 잡을 못 돌린다 — 그래서 러너 프로세스
# 자체를 Linux 컨테이너 안에서 실행하고, 호스트 Docker 소켓을 마운트해 컨테이너 안에서
# 다시 컨테이너(container:/services:/docker build)를 띄울 수 있게 한다.
#
# 서드파티 러너 이미지(myoung34/github-runner 등) 대신 GitHub 공식 릴리스 tarball만 쓴다
# — 이 저장소는 보안 제품이라 공급망 신뢰 표면을 늘리지 않는다(체크섬 검증 포함).
FROM ubuntu:24.04

ARG RUNNER_VERSION=2.335.1
ARG RUNNER_ARCH=arm64
ARG RUNNER_SHA256=6d1e85bfd1a506a8b17c1f1b9b57dba458ffed90898799aaa9f599520b0d9207

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        curl ca-certificates tar gzip jq git sudo docker.io libatomic1 \
    && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash runner \
    && usermod -aG docker runner \
    # 호스트(Docker Desktop) 쪽 docker.sock은 컨테이너 안에서 group=root(GID 0)로 보인다
    # (로컬 `docker` 그룹 GID와 다름) — root 그룹에도 넣어야 실제로 소켓에 접근 가능하다.
    && usermod -aG root runner \
    # GitHub-hosted 러너와 동일하게 runner 계정에 passwordless sudo를 준다 —
    # `playwright install --with-deps`류 스텝이 비대화식으로 apt 설치를 하려면 필요하다
    # (GitHub 공식 러너 이미지의 기본 동작과 동일한 모델; 이미 docker.sock을 마운트해
    # 컨테이너 내부 root 권한과 동등한 능력이 있으므로 추가 공격 표면은 미미하다).
    && echo "runner ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/runner \
    && chmod 0440 /etc/sudoers.d/runner

# 러너 tarball은 이미지 레이어 안의 "시드" 경로(/opt/runner-seed)에 둔다 — 실제 실행은
# 컨테이너 기동 시 RUNNER_HOME(호스트 실경로와 동일한 문자열)으로 복사한 뒤 거기서
# 이뤄진다(엔트리포인트 참고). container:/services: job이 뜰 때 러너가 자기 설치
# 디렉터리(externals 등)까지 호스트 docker 데몬에 마운트 요청하므로, _work뿐 아니라
# 러너 홈 전체가 데몬이 실재를 아는 경로여야 한다("mounts denied" 재발 방지).
WORKDIR /opt/runner-seed

RUN curl -fsSL -o runner.tar.gz \
        "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-${RUNNER_ARCH}-${RUNNER_VERSION}.tar.gz" \
    && echo "${RUNNER_SHA256}  runner.tar.gz" | sha256sum -c - \
    && tar xzf runner.tar.gz \
    && rm runner.tar.gz \
    && ./bin/installdependencies.sh \
    && chown -R runner:runner /opt/runner-seed /home/runner

USER runner

COPY --chown=runner:runner infra/docker/runner-entrypoint.sh /home/runner/entrypoint.sh

ENTRYPOINT ["/home/runner/entrypoint.sh"]
