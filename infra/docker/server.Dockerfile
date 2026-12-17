# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
# RegistryAPI(swiftregistry) + RegistryWorker 멀티스테이지 Swift 빌드.
# build.context 는 저장소 루트(docker-compose의 build.context: .).
#
# 런타임은 `swift:6.1-slim`(Swift 런타임 libs만, 컴파일러·SDK 제외)을 쓴다. 빌드에 쓰는
# `swift:6.1`은 컴파일러 전체를 담아 4.48GB이고, 런타임에는 그중 아무것도 필요하지 않다.
# 런타임 검증은 API CLI의 `--help`와 워커의 공유 라이브러리 로딩으로 구분한다.
# 워커는 `--help`로도 종료하지 않는 장기 실행 스텁이다.
#
# 정적 stdlib(`--static-swift-stdlib`) + distroless 조합은 더 줄일 수 있으나, 공유 런타임을
# 잃고 Foundation 정적 링크의 알려진 제약을 떠안는다 — slim만으로 목표를 달성하므로 하지 않는다.
# 바이너리 자체의 심볼 strip도 보류한다(크래시 심볼화를 잃는 대가가 이득보다 크다).

# 🔴 베이스도 다이제스트로 핀한다 — `swift:6.1` 태그는 패치 릴리스마다 움직여서 같은 커밋의
# 빌드가 재현되지 않는다. 갱신은 `docker buildx imagetools inspect swift:6.1` 의 최상위
# `Digest:` 로 확인해 PR 로.
#
# 🔴 **`docker manifest inspect -v` 를 쓰지 말 것.** 멀티아치 태그에서 그 출력은 매니페스트
# **리스트**라, 거기 들어 있는 플랫폼별 descriptor 의 다이제스트를 집으면 **한 아키텍처에
# 고정**된다. 이 저장소는 실제로 그렇게 arm64 다이제스트를 박아 amd64 호스트에서 배포가
# 깨졌다. 인덱스 다이제스트는 `docker buildx imagetools inspect <tag>` 의 최상위 `Digest:`
# 를 쓴다.
FROM swift:6.1@sha256:e1cdaf7ddc9de37d8561da7a260535236694fca8c1b67d3129d47d8b180a9394 AS build
WORKDIR /build

# 의존성 매니페스트 먼저 복사 → 소스만 바뀔 때 resolve 레이어 캐시 재사용.
COPY server/Package.swift server/Package.resolved ./
COPY scripts/ci-verify-swift-lock.swift /tmp/ci-verify-swift-lock.swift
# SwiftPM may omit inactive pins; every retained pin must match the scanned source lock.
RUN swift /tmp/ci-verify-swift-lock.swift --self-test && cp Package.resolved .source-Package.resolved && swift package resolve && swift /tmp/ci-verify-swift-lock.swift .source-Package.resolved Package.resolved

COPY server/Sources ./Sources
COPY server/Tests ./Tests

# release 빌드로 두 실행 바이너리를 만들고 staging 으로 추린다.
RUN swift build --force-resolved-versions -c release --product swiftregistry \
 && swift build --force-resolved-versions -c release --product RegistryWorker \
 && mkdir -p /staging \
 && BIN="$(swift build --force-resolved-versions -c release --show-bin-path)" \
 && cp "$BIN/swiftregistry" "$BIN/RegistryWorker" /staging/ \
 && cp -R "$BIN/swiftregistry_RegistryAPI.resources" "$BIN/swiftregistry_RegistryCore.resources" /staging/

# 🔴 런타임은 **slim**이다(main 의 #123: 4.87GB → 806MB). 다이제스트 핀을 얹을 때 이 최적화를
# 되돌리지 않도록 주의할 것 — 태그만 보고 `swift:6.1` 로 되돌리면 이미지가 6배가 된다.
FROM swift:6.1-slim@sha256:3729ed3f7d2dab44c5a3ccdde45382c709c460f56eb68c124ae69de04511453d AS runtime
# curl: 컨테이너 healthcheck(/readyz)용 — slim에는 포함돼 있지 않다.
# (빌드 스테이지는 캐시되어 swift 컴파일은 재실행되지 않음.)
# CVE-2026-109518: 런타임은 apt가 필요 없으므로 설치 뒤 제거한다(수정판 없음).
# CVE-2026-150246: 사용자 생성 뒤에는 shadow 도구(login·passwd·adduser)가 필요 없으므로 제거한다(수정판 없음).
# Explicit upgrades cover libraries inherited from the pinned base (USN-8954-1, USN-9466-1, USN-9730-1).
RUN apt-get update && apt-get install -y --no-install-recommends curl libbrotli1 zlib1g libssl3t64 libc-bin libc6 \
 && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc-bin)" ge 2.39-0ubuntu8.13 \
 && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc6)" ge 2.39-0ubuntu8.13 \
 && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libbrotli1)" ge 1.1.0-2ubuntu0.1 \
 && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' zlib1g)" ge 1:1.3.dfsg-3.1ubuntu2.3 \
 && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libssl3t64)" ge 3.0.13-0ubuntu3.18 \
 && rm -rf /var/lib/apt/lists/* \
 && dpkg --purge apt libapt-pkg6.0t64
RUN useradd --create-home --shell /usr/sbin/nologin app \
 && dpkg --purge --force-remove-essential adduser passwd login
WORKDIR /app
COPY --from=build /staging/ /app/
USER app
EXPOSE 8080

# 기본 진입점은 swiftregistry. api는 CMD ["serve"], worker는 compose에서 entrypoint를 RegistryWorker로 덮어쓴다.
ENTRYPOINT ["/app/swiftregistry"]
CMD ["serve"]
