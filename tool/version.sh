#!/usr/bin/env bash
# The version of the app, CLI, server and Helm chart. frontend/pubspec.yaml is
# the source; the other files carry a copy.
#
#   tool/version.sh               print the version; fail if a copy differs
#   tool/version.sh --tag v0.9.1  also fail unless the tag names this version
#   tool/version.sh 0.9.1         set it everywhere and raise the build number
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

pubspec=frontend/pubspec.yaml
settings=frontend/lib/src/features/settings/presentation/settings_screen.dart
site=site/src/lib/download-facts.ts
chart=deploy/selfhost/helm/syncter/Chart.yaml
pkgbuild=packaging/arch/PKGBUILD

current="$(sed -n 's/^version: //p' "$pubspec")"
name="${current%+*}" build="${current#*+}"

fail() { echo "error: $*" >&2; exit 1; }

# replace FILE EXPRESSION — sed -i differs between macOS and Linux.
replace() {
  local new; new="$(mktemp)"
  sed -E "$2" "$1" > "$new"
  cat "$new" > "$1"
  rm -f "$new"
}

case "${1:-}" in
  ''|--tag) ;;
  *)
    # Stores take three plain numbers only, so no "-beta".
    [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] \
      || fail "write the version like 0.9.1"
    name="$1" build=$((build + 1))
    replace "$pubspec" "s/^version: .*/version: $name+$build/"
    replace "$settings" "s/^const _appVersion = .*/const _appVersion = '$name';/"
    replace "$site" "s/^(export const DOWNLOAD_VERSION =).*/\1 '$name';/; s/^(export const DOWNLOAD_BUILD =).*/\1 $build;/"
    replace "$chart" "s/^version: .*/version: $name/; s/^appVersion: .*/appVersion: \"$name\"/"
    replace "$pkgbuild" "s/^pkgver=.*/pkgver=$name/"
    ;;
esac

has() { grep -qxF -- "$2" "$1" || fail "$1 does not say: $2 (run tool/version.sh <version>)"; }
has "$settings" "const _appVersion = '$name';"
has "$site" "export const DOWNLOAD_VERSION = '$name';"
has "$site" "export const DOWNLOAD_BUILD = $build;"
has "$chart" "version: $name"
has "$chart" "appVersion: \"$name\""
has "$pkgbuild" "pkgver=$name"
if [ "${1:-}" = --tag ]; then
  [ "${2:-}" = "v$name" ] || fail "the tag is ${2:-missing}, but the version is v$name"
fi
echo "$name+$build"
