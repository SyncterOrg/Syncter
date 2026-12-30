# Packages

`linux/` and `windows/` hold what `.github/workflows/release.yml` needs to pack the
app. [RELEASING.md](../RELEASING.md) says how a release is made.

## Linux repositories

`.github/workflows/linux-repositories.yml` fills them when a release is published. They
offer the newest version for x86_64. The commands below work from the first release on.

Debian, Ubuntu and their relatives:

```bash
sudo mkdir -p /etc/apt/keyrings
sudo curl -fsSL https://syncterorg.github.io/Syncter/syncter.asc -o /etc/apt/keyrings/syncter.asc
sudo curl -fsSL https://syncterorg.github.io/Syncter/syncter.list -o /etc/apt/sources.list.d/syncter.list
sudo apt update && sudo apt install syncter
```

Fedora and its relatives:

```bash
sudo curl -fsSL https://syncterorg.github.io/Syncter/syncter.repo -o /etc/yum.repos.d/syncter.repo
sudo dnf install syncter
```

Arch and its relatives:

```bash
curl -fsSL https://syncterorg.github.io/Syncter/syncter.asc | sudo pacman-key --add -
sudo pacman-key --lsign-key 605F2B6AF8C7754E335DDB5913973CE817699E59
printf '[syncter]\nServer = https://github.com/SyncterOrg/Syncter/releases/download/linux\n' | sudo tee -a /etc/pacman.conf
sudo pacman -Syu syncter
```

`packaging/linux/try-repositories.sh` makes the same repositories from small stand-in
packages and installs from them. It needs Linux with Docker.

## Keys

| Key | Fingerprint | GitHub secret |
|---|---|---|
| Linux lists | `605F2B6AF8C7754E335DDB5913973CE817699E59` | `LINUX_SIGNING_KEY` |
| Android APKs (SHA-256 of the certificate) | `cb9d832bc3f6f344fdafa66537734c0977e29e1d48e4943f4a564590d0aba3ba` | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` |

A lost or changed key stops updates for everybody who has Syncter already. GitHub never
shows a secret again, so the maintainer keeps a copy outside of GitHub.

The Mac app is signed and notarized with these secrets. They can be replaced without
harm to anybody who has Syncter:

| Secret | What it is |
|---|---|
| `APPLE_CERTIFICATE_BASE64`, `APPLE_CERTIFICATE_PASSWORD` | The "Developer ID Application" certificate of team `9LCLYGBRUP` with its key, as a `.p12` file. It ends on 2028-01-29 |
| `APPLE_PROFILE_BASE64` | The Developer ID profile "Syncter Developer ID" for `org.syncter.app`. It allows Associated Domains, which passkeys need. A new certificate needs a new profile |
| `APPLE_API_KEY`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID` | A team key of the App Store Connect API, for `notarytool` |
