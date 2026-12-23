#!/usr/bin/env bash
# Writes the Homebrew and Scoop files of one release.
#
#   managers.sh VERSION SHA256SUMS OUT
#
# OUT gets homebrew/ and scoop/, the content of the repositories
# SyncterOrg/homebrew-tap and SyncterOrg/scoop-bucket. BASE_URL replaces the
# address of the release in a test.
set -euo pipefail

version="$1" sums="$2" out="$3"
base="${BASE_URL:-https://github.com/SyncterOrg/Syncter/releases/download/v$version}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "not a version: $version" >&2; exit 1; }

# sum FILE: its checksum. A file that is missing in the release stops everything.
sum() {
  awk -v name="$1" '$2 == name { print $1; found = 1 } END { exit !found }' "$sums" \
    || { echo "$sums has no $1" >&2; exit 1; }
}
dmg="$(sum "syncter-$version-macos.dmg")"
cli_mac="$(sum "syncter-cli-$version-macos.tar.gz")"
cli_x86="$(sum "syncter-cli-$version-linux-x86_64.tar.gz")"
cli_arm="$(sum "syncter-cli-$version-linux-aarch64.tar.gz")"
zip="$(sum "syncter-$version-windows-x86_64.zip")"

mkdir -p "$out/homebrew/Casks" "$out/homebrew/Formula" "$out/scoop/bucket"

cat > "$out/homebrew/Casks/syncter.rb" <<EOF
cask "syncter" do
  version "$version"
  sha256 "$dmg"

  url "$base/syncter-#{version}-macos.dmg"
  name "Syncter"
  desc "Encrypted backups and file sync to storage you choose"
  homepage "https://syncter.com/"

  depends_on macos: :ventura

  app "Syncter.app"
  binary "#{appdir}/Syncter.app/Contents/Helpers/syncter"
end
EOF

cat > "$out/homebrew/Formula/syncter-cli.rb" <<EOF
class SyncterCli < Formula
  desc "Encrypted backups and file sync from the command-line"
  homepage "https://syncter.com/"
  version "$version"
  license "AGPL-3.0-only"

  # One file for both processors; Homebrew wants it inside these blocks.
  on_macos do
    on_arm do
      url "$base/syncter-cli-$version-macos.tar.gz"
      sha256 "$cli_mac"
    end
    on_intel do
      url "$base/syncter-cli-$version-macos.tar.gz"
      sha256 "$cli_mac"
    end
  end

  on_linux do
    on_intel do
      url "$base/syncter-cli-$version-linux-x86_64.tar.gz"
      sha256 "$cli_x86"
    end
    on_arm do
      url "$base/syncter-cli-$version-linux-aarch64.tar.gz"
      sha256 "$cli_arm"
    end
  end

  def install
    bin.install "syncter"
    generate_completions_from_executable(bin/"syncter", "completion")
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/syncter version")
  end
end
EOF

cat > "$out/scoop/bucket/syncter.json" <<EOF
{
  "version": "$version",
  "description": "Encrypted backups and file sync to storage you choose",
  "homepage": "https://syncter.com/",
  "license": "AGPL-3.0-only",
  "architecture": {
    "64bit": {
      "url": "$base/syncter-$version-windows-x86_64.zip",
      "hash": "$zip"
    }
  },
  "bin": "bin\\\\syncter.exe",
  "shortcuts": [["syncter.exe", "Syncter"]]
}
EOF

cat > "$out/homebrew/README.md" <<'EOF'
# Syncter for Homebrew

    brew install --cask syncterorg/tap/syncter      # the Mac app, with the syncter command
    brew install syncterorg/tap/syncter-cli         # only the command, macOS and Linux

A workflow of [Syncter](https://github.com/SyncterOrg/Syncter) writes these files with
each release. Please report problems there.
EOF
cat > "$out/scoop/README.md" <<'EOF'
# Syncter for Scoop

    scoop bucket add syncter https://github.com/SyncterOrg/scoop-bucket
    scoop install syncter/syncter

A workflow of [Syncter](https://github.com/SyncterOrg/Syncter) writes these files with
each release. Please report problems there.
EOF
