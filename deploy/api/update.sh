#!/usr/bin/env bash
# Runs on the API host, in /opt/syncter-api.
#
#   update.sh          start the newest published image, if it is not running yet
#   update.sh <tag>    start syncter-api:<tag>, which is on the host already
#
# syncter-api-update.timer runs the first form every few minutes. deploy.sh uses
# the second.
#
# The running version is stopped and its database copied to backups/ first. A
# version that does not become healthy is replaced by the one before it.
set -euo pipefail
umask 077
cd "$(dirname "$(readlink -f "$0")")"
published=ghcr.io/syncterorg/syncter-api:main

exec 9>.update.lock
flock -n 9 || { echo "Another update is running."; exit 0; }

# The server does not start without its data key, so find out first.
grep -Eq '^DATA_ENCRYPTION_KEY=.{8,}' .env \
  || { echo "DATA_ENCRYPTION_KEY is missing in $PWD/.env" >&2; exit 1; }

running="$(docker inspect --format '{{.Config.Image}}' syncter-api 2>/dev/null || true)"
running="${running#syncter-api:}"

if [ $# -gt 0 ]; then
  tag="$1"
else
  docker pull -q "$published" >/dev/null
  revision="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$published")"
  tag="${revision::12}"
  [[ "$tag" =~ ^[0-9a-f]{12}$ ]] || { echo "$published names no commit." >&2; exit 1; }
  # Each published version gets one try. So a version that does not work is not
  # started again and again, and one that was put here by hand stays.
  if [ "$tag" = "$(cat .published 2>/dev/null)" ]; then exit 0; fi
  echo "$tag" > .published
  if [ "$tag" = "$running" ]; then exit 0; fi
  docker tag "$published" "syncter-api:$tag"
fi

# --wait returns only once the healthcheck passes.
start() { SYNCTER_API_TAG="$1" docker compose up -d --wait --wait-timeout 120; }

# Copies hold account data: only the deploy user may read them.
if [ -n "$running" ]; then
  copy="backups/$(date -u +%Y%m%dT%H%M%SZ)"
  mkdir -p "$copy"
  echo "Stopping $running and copying its database to $copy"
  # Whatever goes wrong until the new version starts, the old one comes back.
  trap 'docker start syncter-api >/dev/null' EXIT
  docker stop -t 30 syncter-api >/dev/null
  if ! docker cp syncter-api:/data/sync.db "$copy/sync.db" >/dev/null; then
    echo "The database could not be copied. The old version runs again." >&2
    exit 1
  fi
  # Left only by a server that did not stop cleanly. The database needs them then.
  for sidecar in -wal -journal; do
    docker cp "syncter-api:/data/sync.db$sidecar" "$copy/sync.db$sidecar" >/dev/null 2>&1 || true
  done
fi

echo "Starting $tag"
trap - EXIT
if ! start "$tag"; then
  docker logs --tail 50 syncter-api >&2 || true
  if [ -n "$running" ] && [ "$running" != "$tag" ]; then
    echo "$tag does not work. Starting $running again." >&2
    start "$running"
  fi
  exit 1
fi

# Keep the ten newest copies that this script made. A folder with a longer name was
# put there by a person and stays.
find backups -mindepth 1 -maxdepth 1 -type d -regextype posix-extended \
  -regex 'backups/[0-9]{8}T[0-9]{6}Z' | sort | head -n -10 | xargs -r rm -rf -- || true

# Keep the running image and the previous one to go back to.
docker images syncter-api --format '{{.Tag}}' | grep -vx "$tag" | tail -n +2 \
  | xargs -r -I{} docker rmi syncter-api:{} || true
docker image prune -f --filter label=org.opencontainers.image.title=syncter-api >/dev/null
