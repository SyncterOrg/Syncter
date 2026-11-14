#!/usr/bin/env bash
# Start the local S3/SFTP/WebDAV matrix and print rclone connection settings.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE="$ROOT/docker-compose.test.yml"

CONTEXT="$(docker context show 2>/dev/null || echo default)"
ENDPOINT="$(docker context inspect "$CONTEXT" --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
HOST="127.0.0.1"
case "$ENDPOINT" in
  ssh://*) HOST="${ENDPOINT#ssh://}"; HOST="${HOST#*@}"; HOST="${HOST%%:*}" ;;
esac

docker compose -f "$COMPOSE" up -d

echo "Docker context: $CONTEXT ($ENDPOINT)"
echo "Backend host:   $HOST"
echo "Waiting for S3..."
for _ in $(seq 1 40); do
  if curl -fsS "http://$HOST:9000/" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

echo
echo "Local backend matrix is up:"
echo "  S3:      http://$HOST:9000  access_key=test secret_key=test (moto; create bucket in rclone)"
echo "  SFTP:    sftp://$HOST:2222  user=syncter password=syncter-test-password path=upload"
echo "  WebDAV:  http://$HOST:8080  user=syncter password=syncter-test-password"
echo
echo "Stop with: docker compose -f docker-compose.test.yml down -v"
