#!/usr/bin/env bash
# Ship a locally built syncter-api image to the API host and restart it.
#
#   DEPLOY_HOST=user@host deploy/api/deploy.sh <tag>
#
# Needs: the image syncter-api:<tag> in the local Docker engine, and SSH access
# to $DEPLOY_HOST whose user can run docker. The host keeps
# $DEPLOY_DIR/.env (secrets); this script never prints it.
#
# The server changes its database at the first start of a new version, so the
# running version is stopped and its database copied to $DEPLOY_DIR/backups first.
# To go back: stop the container, put the copy back in /var/lib/syncter without
# the -wal, -shm and -journal files that are there, and start the previous tag.
set -euo pipefail

tag="${1:?usage: deploy.sh <tag>}"
host="${DEPLOY_HOST:?set DEPLOY_HOST to user@host}"
dir="${DEPLOY_DIR:-/opt/syncter-api}"
here="$(cd "$(dirname "$0")" && pwd)"
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=15)

echo "Loading syncter-api:$tag on $host"
docker save "syncter-api:$tag" | gzip -1 | ssh "${ssh_opts[@]}" "$host" 'gunzip | docker load'

# The server does not start without its data key, so find out before the stop.
ssh "${ssh_opts[@]}" "$host" "grep -Eq '^DATA_ENCRYPTION_KEY=.{8,}' '$dir/.env'" \
  || { echo "DATA_ENCRYPTION_KEY is missing in $dir/.env on $host" >&2; exit 1; }

scp "${ssh_opts[@]}" "$here/docker-compose.yml" "$host:$dir/docker-compose.yml"

# Copies hold account data: only the deploy user may read them, and ten are kept.
ssh "${ssh_opts[@]}" "$host" "cd '$dir' && bash -s" <<'REMOTE'
set -euo pipefail
umask 077
[ -n "$(docker ps -aq --filter name='^syncter-api$')" ] || exit 0
copy="backups/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$copy"
echo "Stopping the running version and copying its database to $copy"
docker stop -t 30 syncter-api >/dev/null
if ! docker cp syncter-api:/data/sync.db "$copy/sync.db" >/dev/null; then
  docker start syncter-api >/dev/null
  echo "The database could not be copied. The old version runs again." >&2
  exit 1
fi
# Left only by a server that did not stop cleanly. The database needs them then.
for sidecar in -wal -journal; do
  docker cp "syncter-api:/data/sync.db$sidecar" "$copy/sync.db$sidecar" >/dev/null 2>&1 || true
done
ls -1d backups/*/ | head -n -10 | xargs -r rm -rf --
REMOTE

# --wait returns only once the healthcheck passes, so a broken build fails CI.
ssh "${ssh_opts[@]}" "$host" "cd '$dir' && SYNCTER_API_TAG='$tag' docker compose up -d --wait --wait-timeout 120"

# Keep the running image and the previous one for rollback.
ssh "${ssh_opts[@]}" "$host" "docker images syncter-api --format '{{.Tag}}' | grep -vx '$tag' | tail -n +2 | xargs -r -I{} docker rmi syncter-api:{}" || true

curl -fsS --max-time 15 https://api.syncter.com/api/v1/health
echo
