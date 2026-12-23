#!/usr/bin/env bash
# Ship a locally built syncter-api image to the API host and restart it. The host
# normally fetches published images by itself (update.sh); this is the way by hand.
# The next published image replaces it.
#
#   DEPLOY_HOST=user@host deploy/api/deploy.sh <tag>
#
# Needs: the image syncter-api:<tag> in the local Docker engine, and SSH access
# to $DEPLOY_HOST whose user can run docker. The host keeps
# $DEPLOY_DIR/.env (secrets); this script never prints it.
set -euo pipefail

tag="${1:?usage: deploy.sh <tag>}"
host="${DEPLOY_HOST:?set DEPLOY_HOST to user@host}"
dir="${DEPLOY_DIR:-/opt/syncter-api}"
here="$(cd "$(dirname "$0")" && pwd)"
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=15)

echo "Loading syncter-api:$tag on $host"
docker save "syncter-api:$tag" | gzip -1 | ssh "${ssh_opts[@]}" "$host" 'gunzip | docker load'

scp "${ssh_opts[@]}" "$here/docker-compose.yml" "$here/update.sh" "$host:$dir/"
ssh "${ssh_opts[@]}" "$host" "'$dir/update.sh' '$tag'"

curl -fsS --max-time 15 https://api.syncter.com/api/v1/health
echo
