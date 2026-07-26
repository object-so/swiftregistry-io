# syntax=docker/dockerfile:1
# RegistryAPI(swiftregistry) + RegistryWorker 멀티스테이지 Swift 빌드.
# build.context 는 저장소 루트(docker-compose의 build.context: .).
# 런타임은 신뢰성 우선으로 swift:6.1(Swift 런타임 libs 포함)을 사용한다.
# 이미지 슬림화(정적 stdlib + 최소 베이스 이미지)는 Phase 14 하드닝에서 진행한다.

# 🔴 베이스도 다이제스트로 핀한다 — `swift:6.1` 태그는 패치 릴리스마다 움직여서 같은 커밋의
# 빌드가 재현되지 않는다. 갱신은 `docker manifest inspect -v swift:6.1` 로 확인해 PR 로.
FROM swift:6.1@sha256:5471bba901ff5083cd664b0d2d7cad4738643dfc5bb166f9f90c8e0ac2dbb84a AS build
WORKDIR /build

# 의존성 매니페스트 먼저 복사 → 소스만 바뀔 때 resolve 레이어 캐시 재사용.
COPY server/Package.swift server/Package.resolved ./
RUN swift package resolve

COPY server/Sources ./Sources
COPY server/Tests ./Tests

# release 빌드로 두 실행 바이너리를 만들고 staging 으로 추린다.
RUN swift build -c release --product swiftregistry \
 && swift build -c release --product RegistryWorker \
 && mkdir -p /staging \
 && BIN="$(swift build -c release --show-bin-path)" \
 && cp "$BIN/swiftregistry" "$BIN/RegistryWorker" /staging/

FROM swift:6.1@sha256:5471bba901ff5083cd664b0d2d7cad4738643dfc5bb166f9f90c8e0ac2dbb84a AS runtime
# curl: 컨테이너 healthcheck(/readyz)용. (빌드 스테이지는 캐시되어 swift 컴파일은 재실행되지 않음.)
RUN apt-get update && apt-get install -y --no-install-recommends curl \
 && rm -rf /var/lib/apt/lists/*
RUN useradd --create-home --shell /usr/sbin/nologin app
WORKDIR /app
COPY --from=build /staging/ /app/
USER app
EXPOSE 8080

# 기본 진입점은 swiftregistry. api는 CMD ["serve"], worker는 compose에서 entrypoint를 RegistryWorker로 덮어쓴다.
ENTRYPOINT ["/app/swiftregistry"]
CMD ["serve"]
