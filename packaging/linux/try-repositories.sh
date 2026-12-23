#!/usr/bin/env bash
# Makes the repositories from small stand-in packages and a throwaway key, and
# installs from each of them in a clean Debian, Fedora and Arch container.
# Needs Docker, nfpm and the tools of repositories.sh.
set -euo pipefail
cd "$(dirname "$0")/../.."

work="$(mktemp -d)"
server=
trap 'kill $server 2>/dev/null || true; rm -rf "$work"' EXIT

export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key 'Test <test@example.com>' rsa3072 sign never

VERSION="$(tool/version.sh)"
VERSION="${VERSION%+*}"
BUNDLE="$work/bundle"
export VERSION BUNDLE
mkdir -p "$BUNDLE/bin" "$work/www/rpms"
printf '#!/bin/sh\necho "stand-in %s"\n' "$VERSION" | tee "$BUNDLE/syncter" > "$BUNDLE/bin/syncter"
chmod +x "$BUNDLE/syncter" "$BUNDLE/bin/syncter"
for format in deb:deb rpm:rpm archlinux:pkg.tar.zst; do
  nfpm package -f packaging/linux/nfpm.yaml -p "${format%:*}" -t "$work/www/rpms/syncter-$VERSION-linux-x86_64.${format#*:}"
done

host="http://$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}'):8099"
RELEASE_URL="$host/release" PAGES_URL="$host/pages" RPM_URL="$host/rpms" \
  packaging/linux/repositories.sh "$work/www/rpms" "$work/www"
python3 -m http.server 8099 --directory "$work/www" >/dev/null 2>&1 &
server=$!
sleep 2

try() {
  echo "::group::$1"
  docker run --rm -e "P=$host/pages" -e "R=$host/release" "$1" sh -euc "$2; test \"\$(syncter)\" = 'stand-in $VERSION'"
  echo "::endgroup::"
}
# shellcheck disable=SC2016 # the variables belong to the container
{
  try debian:12 'apt-get update -qq; apt-get install -y -qq curl >/dev/null
    mkdir -p /etc/apt/keyrings
    curl -fsS "$P/syncter.asc" -o /etc/apt/keyrings/syncter.asc
    curl -fsS "$P/syncter.list" -o /etc/apt/sources.list.d/syncter.list
    apt-get update; apt-get install -y -qq syncter >/dev/null'
  try fedora:latest 'curl -fsS "$P/syncter.repo" -o /etc/yum.repos.d/syncter.repo
    dnf install -y -q syncter >/dev/null'
  try archlinux:latest 'pacman-key --init; curl -fsS "$P/syncter.asc" | pacman-key --add -
    pacman-key --lsign-key test@example.com
    printf "[syncter]\nSigLevel = Required\nServer = %s\n" "$R" >> /etc/pacman.conf
    pacman -Syu --noconfirm >/dev/null; pacman -S --noconfirm syncter >/dev/null'
}

# A changed list must be refused.
sed -i 's/^Version: .*/Version: 99/' "$work/www/release/Packages"
rm "$work/www/release/Packages.gz"
# shellcheck disable=SC2016
if docker run --rm -e "P=$host/pages" debian:12 sh -ec 'apt-get update -qq; apt-get install -y -qq curl >/dev/null
  mkdir -p /etc/apt/keyrings; curl -fsS "$P/syncter.asc" -o /etc/apt/keyrings/syncter.asc
  curl -fsS "$P/syncter.list" -o /etc/apt/sources.list.d/syncter.list
  apt-get update; apt-get install -y syncter' > "$work/refused.log" 2>&1; then
  echo "apt accepted a changed list." >&2
  exit 1
fi
grep -i 'hash sum mismatch\|unexpected size' "$work/refused.log"
echo "All three repositories work."
