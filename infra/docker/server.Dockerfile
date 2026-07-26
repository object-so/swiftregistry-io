# syntax=docker/dockerfile:1
# RegistryAPI(swiftregistry) + RegistryWorker 멀티스테이지 Swift 빌드.
# build.context 는 저장소 루트(docker-compose의 build.context: .).
#
# 런타임은 `swift:6.1-slim`(Swift 런타임 libs만, 컴파일러·SDK 제외)을 쓴다. 빌드에 쓰는
# `swift:6.1`은 컴파일러 전체를 담아 4.48GB이고, 런타임에는 그중 아무것도 필요하지 않다.
# 두 바이너리를 slim 위에서 직접 실행해 **누락 공유 라이브러리 0 + `--help` 정상 동작**을
# 실측 확인한 뒤 전환했다(#123).
#
# 정적 stdlib(`--static-swift-stdlib`) + distroless 조합은 더 줄일 수 있으나, 공유 런타임을
# 잃고 Foundation 정적 링크의 알려진 제약을 떠안는다 — slim만으로 목표를 달성하므로 하지 않는다.
# 바이너리 자체의 심볼 strip도 보류한다(크래시 심볼화를 잃는 대가가 이득보다 크다).

FROM swift:6.1 AS build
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

FROM swift:6.1-slim AS runtime
# curl: 컨테이너 healthcheck(/readyz)용 — slim에는 포함돼 있지 않다.
# (빌드 스테이지는 캐시되어 swift 컴파일은 재실행되지 않음.)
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
