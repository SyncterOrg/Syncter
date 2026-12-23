#!/usr/bin/env bash
# Makes the signed apt, dnf and pacman repositories of one release.
#
#   repositories.sh PACKAGES OUT
#
# PACKAGES holds the .deb, .rpm and .pkg.tar.zst of the release. OUT gets
#   release/  the files of the GitHub release "linux": apt and pacman read it
#   pages/    the website with the key and the dnf repository
#
# The newest key in the GnuPG home signs. RELEASE_URL, RPM_URL and PAGES_URL say
# where the files will be. Each repository offers this one version; older ones
# stay in the GitHub releases.
set -euo pipefail

packages="$(realpath "$1")"
mkdir -p "$2/release" "$2/pages/rpm"
out="$(realpath "$2")"
: "${RELEASE_URL:?}" "${RPM_URL:?}" "${PAGES_URL:?}"

# apt: a flat repository, every file next to the other.
cp "$packages"/*.deb "$out/release/"
cd "$out/release"
apt-ftparchive packages . | sed 's|^Filename: \./|Filename: |' > Packages
gzip -9nk Packages
apt-ftparchive -o APT::FTPArchive::Release::Origin=Syncter \
  -o APT::FTPArchive::Release::Label=Syncter \
  -o APT::FTPArchive::Release::Architectures=amd64 release . > "$out/Release"
mv "$out/Release" .
gpg --batch --yes --clearsign -o InRelease Release
rm Release

# pacman: the database "syncter" next to its package.
cp "$packages"/*.pkg.tar.zst .
gpg --batch --yes --detach-sign ./*.pkg.tar.zst
repo-add --sign syncter.db.tar.gz ./*.pkg.tar.zst
# repo-add makes links, and a GitHub release holds only files.
for file in syncter.db syncter.files; do
  cp --remove-destination "$(realpath "$file")" "$file"
  cp --remove-destination "$(realpath "$file.sig")" "$file.sig"
done
rm -f syncter.*.tar.gz syncter.*.tar.gz.sig ./*.old ./*.old.sig

# dnf: only the lists. They point to the .rpm in the GitHub release.
cp "$packages"/*.rpm "$out/pages/rpm/"
createrepo_c --quiet --baseurl "$RPM_URL/" "$out/pages/rpm"
rm "$out"/pages/rpm/*.rpm
gpg --batch --yes --armor --detach-sign "$out/pages/rpm/repodata/repomd.xml"
gpg --armor --export > "$out/pages/syncter.asc"
cat > "$out/pages/syncter.repo" <<EOF
[syncter]
name=Syncter
baseurl=$PAGES_URL/rpm
enabled=1
# The signed list holds the checksum of the package.
repo_gpgcheck=1
gpgcheck=0
gpgkey=$PAGES_URL/syncter.asc
EOF
cat > "$out/pages/syncter.list" <<EOF
deb [arch=amd64 signed-by=/etc/apt/keyrings/syncter.asc] $RELEASE_URL ./
EOF
cat > "$out/pages/index.html" <<EOF
<!doctype html>
<meta charset="utf-8">
<meta http-equiv="refresh" content="0; url=https://syncter.com/">
<title>Syncter packages</title>
<a href="https://syncter.com/">syncter.com</a>
EOF
