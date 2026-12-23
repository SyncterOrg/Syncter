# syntax=docker/dockerfile:1.7
#
# Production image for the single-container Syncter self-host deployment.
#
# Build context is the REPOSITORY ROOT (see docker-compose.yml):
#   docker build -f deploy/selfhost/Dockerfile -t syncter-server:selfhost .
#
# The server embeds its own web placeholder (go/cmd/server/embedded_web). No
# Flutter build is required and no external asset CDN/cloud service is used.

ARG GO_VERSION=1.26
ARG ALPINE_VERSION=3.22

FROM golang:${GO_VERSION}-alpine AS build

# CGO is required by gorm's SQLite driver and by the embedded restic adapter.
# Keep this list aligned with go/cmd/server/Dockerfile.e2e.
RUN apk add --no-cache build-base ca-certificates git

WORKDIR /src/go

# The go module uses: replace github.com/restic/restic => ../restic-fork
COPY go/go.mod go/go.sum ./
COPY restic-fork/go.mod restic-fork/go.sum /src/restic-fork/
RUN go mod download

COPY go /src/go
COPY restic-fork /src/restic-fork

# The health check answers with it.
ARG VERSION=dev
# -buildvcs=false keeps the build working when .git is not in the build context.
# -trimpath and -s -w keep the runtime image smaller and paths reproducible.
RUN CGO_ENABLED=1 go build \
      -trimpath \
      -buildvcs=false \
      -ldflags="-s -w -X main.version=$VERSION" \
      -o /out/syncter-server \
      ./cmd/server

FROM alpine:${ALPINE_VERSION}

# wget is used by HEALTHCHECK / compose healthcheck. tzdata keeps log
# timestamps sane when TZ is set.
RUN apk add --no-cache ca-certificates tzdata wget \
 && addgroup -S -g 10001 syncter \
 && adduser -S -D -H -u 10001 -G syncter -s /sbin/nologin syncter \
 && mkdir -p /data/secrets \
 && chown -R 10001:10001 /data \
 && chmod 700 /data/secrets

COPY --from=build --chown=10001:10001 /out/syncter-server /usr/local/bin/syncter-server

# /tmp is a tmpfs in docker-compose (read-only root filesystem). HOME/TMPDIR
# are pointed there so no process tries to write to the image layer.
ENV HOME=/tmp \
    TMPDIR=/tmp \
    XDG_CACHE_HOME=/tmp/.cache

WORKDIR /data
USER 10001:10001
EXPOSE 8080
VOLUME ["/data"]

# The server answers GET /api/v1/health with {"status":"ok",...}.
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/api/v1/health || exit 1

ENTRYPOINT ["/usr/local/bin/syncter-server"]
