#!/usr/bin/env bash
# Packs the Linux bundle that `./build_variants.sh linux` made into dist/:
# .deb, .rpm, .pkg.tar.zst, AppImage and .tar.gz.
#
# Needs nfpm and appimagetool on the PATH, and the AppImage runtime file in
# APPIMAGE_RUNTIME.
set -euo pipefail
cd "$(dirname "$0")/../.."

VERSION="$(tool/version.sh)"
VERSION="${VERSION%+*}" # without the build number
BUNDLE=frontend/build/linux/x64/release/bundle
export VERSION BUNDLE
for file in syncter bin/syncter lib/librestic_ffi.so; do
  [ -f "$BUNDLE/$file" ] || { echo "$BUNDLE/$file is missing. Run ./build_variants.sh linux first." >&2; exit 1; }
done
mkdir -p dist
name="syncter-$VERSION-linux-x86_64"

for format in deb rpm archlinux; do
  case "$format" in archlinux) end=pkg.tar.zst ;; *) end="$format" ;; esac
  nfpm package -f packaging/linux/nfpm.yaml -p "$format" -t "dist/$name.$end"
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cp -R "$BUNDLE" "$work/syncter"
cp LICENSE "$work/syncter/"
tar -C "$work" --owner=0 --group=0 --numeric-owner -czf "dist/$name.tar.gz" syncter

app="$work/Syncter.AppDir"
mkdir -p "$app/usr/lib" "$app/usr/share/metainfo"
cp -R "$BUNDLE" "$app/usr/lib/syncter"
ln -s usr/lib/syncter/syncter "$app/AppRun"
cp packaging/linux/org.syncter.app.desktop "$app/"
cp packaging/linux/org.syncter.app.metainfo.xml "$app/usr/share/metainfo/org.syncter.app.appdata.xml"
cp frontend/linux/runner/resources/app_icon.png "$app/org.syncter.app.png"
ARCH=x86_64 appimagetool --runtime-file "$APPIMAGE_RUNTIME" "$app" "dist/$name.AppImage"
