#!/usr/bin/env bash
# Ship a locally built syncter-api image to the API host and restart it.
#
#   DEPLOY_HOST=user@host deploy/api/deploy.sh <tag>
#
# Needs: the image syncter-api:<tag> in the local Docker engine, and SSH access
# to $DEPLOY_HOST whose user can run docker. The host keeps
# $DEPLOY_DIR/.env (secrets); this script never reads or prints it.
set -euo pipefail

tag="${1:?usage: deploy.sh <tag>}"
host="${DEPLOY_HOST:?set DEPLOY_HOST to user@host}"
dir="${DEPLOY_DIR:-/opt/syncter-api}"
here="$(cd "$(dirname "$0")" && pwd)"
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=15)

echo "Loading syncter-api:$tag on $host"
docker save "syncter-api:$tag" | gzip -1 | ssh "${ssh_opts[@]}" "$host" 'gunzip | docker load'

scp "${ssh_opts[@]}" "$here/docker-compose.yml" "$host:$dir/docker-compose.yml"

# --wait returns only once the healthcheck passes, so a broken build fails CI.
ssh "${ssh_opts[@]}" "$host" "cd '$dir' && SYNCTER_API_TAG='$tag' docker compose up -d --wait --wait-timeout 120"

# Keep the running image and the previous one for rollback.
ssh "${ssh_opts[@]}" "$host" "docker images syncter-api --format '{{.Tag}}' | grep -vx '$tag' | tail -n +2 | xargs -r -I{} docker rmi syncter-api:{}" || true

curl -fsS --max-time 15 https://api.syncter.com/api/v1/health
echo
