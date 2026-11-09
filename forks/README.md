# Local fork: appium-flutter-integration-driver

- **Upstream:** https://github.com/AppiumTestDistribution/appium-flutter-integration-driver
- **Base:** `941401d` (`chore(release): 2.0.3`)
- **Branch:** `syncter/fix-macos-wda-deployment-target`
- **Commit:** `fix(macos): repair WebDriverAgentMac deployment target for Xcode 16+`
- **Patch:** [`0001-macos-wda-deployment-target.patch`](0001-macos-wda-deployment-target.patch)

The clone itself is ignored by the app repo (`forks/appium-flutter-integration-driver/`),
so this directory tracks only the reviewable patch and these notes. To publish it:

```bash
cd forks/appium-flutter-integration-driver
git push origin syncter/fix-macos-wda-deployment-target
# or: git push git@github.com:<you>/appium-flutter-integration-driver.git \
#        syncter/fix-macos-wda-deployment-target
```

## The fix

`WebDriverAgentMac` ships with `MACOSX_DEPLOYMENT_TARGET = 10.15`. Xcode 16+
(and Xcode 27.1 here) only accepts 12.0+, so the Mac2 sub-driver’s
`xcodebuild` exits 65 before an Appium session can start. Mac2 exposes no
capability for the deployment target, so the fork repairs the bundled
`project.pbxproj` once per macOS session, before `Mac2Driver.createSession`.

Verified after the patch:

```
** TEST BUILD SUCCEEDED **
```

Launching the runner still requires macOS **Automation Mode** to be enabled for
the current user (one-time, admin password):

```bash
sudo automationmodetool enable-automationmode-without-authentication
```

Without it, WDA builds but fails with “Timed out while enabling automation mode”.

## Build / install locally

```bash
cd forks/appium-flutter-integration-driver
npm install --legacy-peer-deps --ignore-scripts
npx tsc          # emits build/; exits 2 on pre-existing Appium-3.8 type drift
appium driver uninstall flutter-integration
appium driver install --source=local "$PWD"
appium driver list --installed
```

`npm run build` runs the same `tsc`; the type errors are upstream drift
(`appium/support` path, internal proxy types) and are not introduced by this
patch. The emitted JavaScript is what Appium loads.

## Why a fork instead of a capability

- `MACOSX_DEPLOYMENT_TARGET` is hard-coded in the Xcode project and in Mac2’s
  `xcodebuild` invocation; there is no Appium capability to override it.
- Patch the project once per session is idempotent and survives re-installs of
  the bundled Mac2 driver.

Upstreaming this as a PR (or going further and making Mac2 build with the host
deployment target) is the right long-term fix.


---

# Restic fork

- **Repository:** https://github.com/SyncterOrg/restic
- **Branch:** `expose-internals` (tracked by the `restic-fork` submodule)
- **Current HEAD:** `d29614114` — merge of upstream `dd09b6bd0` (restic master,
  41 commits) on top of the internals export.
- **Included fix:** `7be69bd2c` — `LoadIndex` tolerates a nil progress-counter
  factory, which the FFI bridge passes.

The fork exports `internal/*` packages through `pkg/client_adapter` and keeps
the Wasm/FFI entrypoints building. Update it with:

```bash
cd restic-fork
git remote add upstream https://github.com/restic/restic.git  # once
git fetch upstream --tags
git checkout expose-internals
git merge upstream/master
go build ./... && go test ./internal/repository/... ./internal/restic/...
cd .. && go build ./... && ./build_ffi.sh macos
```

Resolve API drift in `go/cmd/ffi` / `pkg/client_adapter`, then commit and push
`expose-internals`. The app repo's gitlink should point at the pushed commit.
