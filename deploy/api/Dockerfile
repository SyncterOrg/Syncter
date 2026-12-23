# syntax=docker/dockerfile:1.7
#
# Production image for api.syncter.com.
#
# Build context is the REPOSITORY ROOT. CI builds the embedded Flutter web
# client into go/cmd/server/embedded_web first, then:
#   docker buildx build --platform linux/arm64 -f deploy/api/Dockerfile .
#
# The build stage runs on the builder's own platform and cross-compiles, so an
# amd64 runner produces the arm64 binary without QEMU. The runtime stage only
# copies that binary into a distroless glibc image (no shell, no package
# manager), so it needs no RUN step on the target platform either.

ARG GO_VERSION=1.26

FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-bookworm AS build
ARG TARGETARCH

# go-sqlite3 needs CGO, so cross builds need a cross C compiler.
# shortcut: only amd64 -> arm64 cross builds are wired up; add a toolchain here
# for other pairs.
RUN if [ "$TARGETARCH" != "$(go env GOARCH)" ]; then \
      apt-get update \
      && apt-get install -y --no-install-recommends gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
      && rm -rf /var/lib/apt/lists/*; \
    fi

WORKDIR /src/go

# The go module uses: replace github.com/restic/restic => ../restic-fork
COPY go/go.mod go/go.sum ./
COPY restic-fork/go.mod restic-fork/go.sum /src/restic-fork/
RUN --mount=type=cache,target=/go/pkg/mod go mod download

COPY go /src/go
COPY restic-fork /src/restic-fork

# The health check answers with it.
ARG VERSION=dev
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    if [ "$TARGETARCH" = "$(go env GOARCH)" ]; then CC=gcc; else CC=aarch64-linux-gnu-gcc; fi \
    && CC=$CC CGO_ENABLED=1 GOOS=linux GOARCH=$TARGETARCH go build \
      -trimpath \
      -buildvcs=false \
      -ldflags="-s -w -X main.version=$VERSION" \
      -o /out/syncter-server \
      ./cmd/server

FROM gcr.io/distroless/base-debian12:nonroot

COPY --from=build /out/syncter-server /usr/local/bin/syncter-server

# The server opens sync.db relative to the working directory unless DB_PATH is
# set; /data is the persistent volume.
ENV HOME=/data \
    TMPDIR=/tmp
WORKDIR /data
EXPOSE 8080

# Distroless has no wget/curl; the binary probes its own health endpoint.
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=3 \
  CMD ["/usr/local/bin/syncter-server", "healthcheck"]

ENTRYPOINT ["/usr/local/bin/syncter-server"]
