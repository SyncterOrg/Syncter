#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GO_DIR="$ROOT_DIR/go"
COMPOSE_FILE="$GO_DIR/tests/integration/docker-compose.yml"
KEEP_TARGETS=0

usage() {
  cat <<'USAGE'
Usage: tool/run_target_tests.sh [options]

Runs the Go tests that need the Docker storage targets.

Options:
  --keep-targets         Leave the Docker test stack and data volumes running
  -h, --help             Show this help
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --keep-targets)
      KEEP_TARGETS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

for command_name in go docker; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Required command not found: $command_name" >&2
    exit 1
  fi
done

cleanup() {
  if [ "$KEEP_TARGETS" -eq 0 ]; then
    docker compose -f "$COMPOSE_FILE" down -v --remove-orphans || true
  fi
}
trap cleanup EXIT

docker compose -f "$COMPOSE_FILE" up -d --build --wait --remove-orphans
docker compose -f "$COMPOSE_FILE" exec -T minio \
  mc alias set syncter http://localhost:9000 minioadmin minioadmin
docker compose -f "$COMPOSE_FILE" exec -T minio \
  mc mb --ignore-existing syncter/syncter-e2e

cd "$GO_DIR"
SYNCTER_REQUIRE_TARGETS=1 go test \
  ./cmd/server ./tests/oauthmock ./tests/integration
