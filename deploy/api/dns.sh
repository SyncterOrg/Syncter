#!/usr/bin/env bash
# Point api.syncter.com at the API host with the Cloudflare `cf` CLI.
# Idempotent: creates the A record when missing, otherwise overwrites it.
#
#   API_IP=1.2.3.4 deploy/api/dns.sh
#
# The record stays DNS-only (not proxied): Traefik on the host gets its
# certificate through the Let's Encrypt HTTP-01 challenge on port 80, and the
# host has no public IPv6 address, so there is no AAAA record.
set -euo pipefail

zone="${ZONE:-syncter.com}"
name="${API_NAME:-api.syncter.com}"
ip="${API_IP:?set API_IP to the public IPv4 address of the API host}"
body=$(printf '{"type":"A","name":"%s","content":"%s","ttl":1,"proxied":false,"comment":"Syncter API host (Traefik + docker compose)"}' "$name" "$ip")

id=$(cf dns records list -z "$zone" --name "$name" --type A -q | jq -r '.[0].id // empty')
if [ -z "$id" ]; then
  cf dns records create -z "$zone" --body "$body" -q | jq '{name, type, content, proxied}'
else
  cf dns records update "$id" -z "$zone" --body "$body" -q | jq '{name, type, content, proxied}'
fi
