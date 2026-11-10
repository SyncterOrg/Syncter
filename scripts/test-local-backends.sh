#!/usr/bin/env bash
# Start the local S3/SFTP/WebDAV matrix and print rclone connection settings.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE="$ROOT/docker-compose.test.yml"

docker compose -f "$COMPOSE" up -d

echo "Waiting for S3..."
for _ in $(seq 1 40); do
  if curl -fsS http://127.0.0.1:9000/ >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

echo
echo "Local backend matrix is up:"
echo "  S3:      http://127.0.0.1:9000  access_key=test secret_key=test (moto; create bucket in rclone)"
echo "  SFTP:    sftp://127.0.0.1:2222  user=syncter password=syncter-test-password path=upload"
echo "  WebDAV:  http://127.0.0.1:8080  user=syncter password=syncter-test-password"
echo
echo "Stop with: docker compose -f docker-compose.test.yml down -v"
