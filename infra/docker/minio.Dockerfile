FROM --platform=$BUILDPLATFORM golang:1.27.5-bookworm@sha256:d4287285014a0f2664e06158c254c19ac707abbdc2120e66cf6a5b6b6d29ed8f AS build
ARG TARGETARCH
ENV GOTOOLCHAIN=local CGO_ENABLED=0
WORKDIR /src
RUN test "$TARGETARCH" = amd64 \
    && curl --fail --location --silent --show-error \
      https://codeload.github.com/minio/minio/tar.gz/07c3a429bfed433e49018cb0f78a52145d4bedeb -o /tmp/source.tar.gz \
    && printf '%s  %s\n' 8819e3e7817e46b7b3798f8f200ead208562e571563c2e040352378031abe9f2 /tmp/source.tar.gz | sha256sum -c - \
    && tar -xzf /tmp/source.tar.gz --strip-components=1
COPY minio-get-object-denial.patch minio-security-dependencies.patch /tmp/
RUN git apply --check /tmp/minio-get-object-denial.patch \
    && git apply /tmp/minio-get-object-denial.patch \
    && git apply --check /tmp/minio-security-dependencies.patch \
    && git apply /tmp/minio-security-dependencies.patch \
    && sha256sum go.mod go.sum > /tmp/module-locks.sha256 \
    && GOOS=linux GOARCH="$TARGETARCH" go build -mod=readonly -p 2 -tags kqueue -trimpath \
      -ldflags='-s -w -X github.com/minio/minio/cmd.Version=2025-09-07T16:13:09Z -X github.com/minio/minio/cmd.ReleaseTag=RELEASE.2025-09-07T16-13-09Z.swiftregistry.1 -X github.com/minio/minio/cmd.CommitID=07c3a429bfed433e49018cb0f78a52145d4bedeb -X github.com/minio/minio/cmd.ShortCommitID=07c3a429bfed -X github.com/minio/minio/cmd.CopyrightYear=2025' \
      -o /out/minio . \
    && go mod verify \
    && sha256sum -c /tmp/module-locks.sha256

FROM alpine:3.24.4@sha256:0f49f331d9212aff11b932863be4eb01cdf962969aa86dab7d1ee21ac6f5f52b
# Scheduled backups use curl for readiness. Require fixes newer than the base image.
# Alpine keeps only the latest revision, so exact pins break on every rebuild; floors keep the fix.
RUN apk add --no-cache 'curl>=8.23.0-r0' \
      'busybox>=1.37.0-r34' 'busybox-binsh>=1.37.0-r34' 'ssl_client>=1.37.0-r34' \
      'libcrypto3>=3.5.10-r0' 'libssl3>=3.5.10-r0' 'zlib>=1.4-r0' \
    && addgroup -S -g 10001 minio \
    && adduser -S -D -u 10001 -G minio -h /home/minio minio \
    && mkdir -p /data \
    && chown 10001:10001 /data \
    && chmod 700 /data
COPY --from=build /out/minio /usr/bin/minio
COPY --from=build /src/LICENSE /licenses/minio/LICENSE
COPY --from=build /usr/local/go/LICENSE /licenses/go/LICENSE
COPY --from=build /src/go.mod /src/go.sum /licenses/minio/
COPY minio-get-object-denial.patch minio-security-dependencies.patch minio.Dockerfile /licenses/minio/
USER 10001:10001
ENTRYPOINT ["/bin/sh", "-c", "if [ \"$1\" != minio ]; then set -- minio \"$@\"; fi; exec \"$@\"", "minio"]
CMD ["server", "/data"]
LABEL org.opencontainers.image.source="https://github.com/object-so/swiftregistry-io" \
      org.opencontainers.image.version="RELEASE.2025-09-07T16-13-09Z.swiftregistry.1" \
      release="RELEASE.2025-09-07T16-13-09Z.swiftregistry.1" \
      version="RELEASE.2025-09-07T16-13-09Z.swiftregistry.1" \
      vcs-ref="07c3a429bfed433e49018cb0f78a52145d4bedeb"
