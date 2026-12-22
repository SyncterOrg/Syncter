# Test automation strategy: native `integration_test` vs Appium

**Date:** 2026-10-23 · **Tested with:** Flutter 3.47.7 (Dart 3.13.5) · **Appium:** 3.8.0
**Decision:** the Appium Flutter **Integration** driver is the automation
harness (used by `tool/automation`), with a local fork that fixes macOS. Native
`integration_test` remains the fast Dart-level gate and the fallback for any
surface Appium cannot reach. The legacy Appium Flutter driver is not
recommended. Patrol was removed.

---

## 1. What we compared

| Harness | Version | Under the hood | Platforms |
|---|---|---|---|
| Flutter `integration_test` | SDK | Runs Dart test code inside the app; `flutter test` or `flutter drive` | Android, iOS, web (via chromedriver), macOS, Linux, Windows |
| Appium Flutter **Integration** Driver | 2.0.3 | Starts an HTTP server inside the app (`appium_flutter_server`), proxies to UIAutomator2/XCUITest/Mac2 | Android, iOS, Mac |
| Appium **Flutter** Driver (legacy) | 4.1.0 | Speaks the Dart VM Service `ext.flutter.driver` through `flutter_driver` | Android, iOS only |
| Patrol | 4.10.0 *(removed)* | Native plugin + generated test bundles | Android, iOS |

---

## 2. What actually ran (and what happened)

| | Android (API 34 emulator) | iOS (27.0 simulator) | macOS (Xcode 27.1) | Web (Chrome 156 + chromedriver) |
|---|---|---|---|
| **Native `integration_test`** | ✅ `flutter test … -d emulator-5554` — boots the real app, reaches first run, opens local setup | ✅ iOS simulator, 2/2 passed | ✅ `flutter drive … -d macos` — 2/2 passed | ✅ `flutter drive … -d web-server` + chromedriver — passed |
| **Appium Integration Driver** | ✅ session → tap local setup → verify sheet → screenshot | ✅ iOS simulator, headless → same journey, screenshot | ⚠️ WDA build fixed in the fork; session launch still blocked by macOS Automation Mode authentication | ✅ via Appium Chromium driver on Flutter’s semantics tree (`--platform web`) |
| **Appium legacy driver** | ⚠️ session, `getText`, tap, `waitFor` all worked; `screenshot` command crashes against Flutter 3.47; first `get_text` can fail when a finder matches more than one widget (“Too many elements”) | ⛔ Not supported (README TODO) | ⛔ Not supported | ⛔ Not supported |
| **Patrol** | removed | removed | removed | removed |

Evidence: `artifacts/automation/android.png`, `ios.png`, `web.png` (unified
runner), plus `artifacts/ui/appium-integration.png` and `appium-legacy.png` for
the earlier legacy comparison.

Key console results:

```
# Appium Integration Driver — Android
found title: {"element-…":"…"}
tapped set up local backup
found sheet title: {"element-…":"…"}
screenshot written

# Appium legacy driver — Android
title text: "Back up this device"
tapped set up local backup
sheet visible: "<serialized finder>"
legacy journey completed; adb screenshot written

# Native integration_test
00:02 +1: All tests passed!      # Android
00:02 +2: All tests passed!      # macOS
All tests passed.                # web (flutter drive)
```

Why Patrol went: it forced a native plugin into the app, produced
`GeneratedPluginRegistrant`/release-build coupling (the release APK only built
after deleting a stale registrant), emitted the “plugins apply KGP” warning, and
its finders were less reliable than the native runner for this app. The trade-off
is that Patrol-only journeys (`oauth_mock_test`, `oauth_real_test`,
`storage_targets_test`) are gone; the target-backed S3 journey already exists in
`integration_test/support/platform_journey.dart`, and the OAuth cases should be
re-added there if they are still wanted.

---

## 3. Trade-offs

| Criterion | Native `integration_test` | Appium Flutter Integration Driver | Legacy Appium Flutter driver |
|---|---|---|---|
| Test language | Dart | Any Appium client (TS, Java, Python, Ruby…) | Any Appium client |
| Black-box / release build | No — test code ships in the binary | Closer, but still needs `appium_flutter_server` in the app | No — requires `flutter_driver` extension in a debug/profile build |
| Native dialogs, WebViews, cross-app | No (in-app only) | Yes — switch to native contexts, handle permission dialogs, OTP apps | Yes (native contexts) |
| Desktop | macOS, Linux, Windows | Mac (claimed; not working in this environment) | No |
| Web | Yes (chromedriver) | No | No |
| Device farms | Limited | Yes (Sauce Labs, LambdaTest, etc.) | Yes |
| Multi-device in one run | No | Yes | Yes |
| Speed / setup | Fast, one command, no server | Appium server + driver + instrumented build | Appium server + driver + VM-service attach |
| Debuggability | Dart stack traces, `tester.takeException`, hot reload | WebDriver errors, element lookups | VM service, but brittle |
| Maintenance risk | Flutter-owned, current | Community; built on `integration_test` | Built on `flutter_driver`; screenshot/error handling already broken here |

---

## 4. Patched driver: macOS fix

[`forks/0001-macos-wda-deployment-target.patch`](../forks/0001-macos-wda-deployment-target.patch)
repairs the WebDriverAgentMac project that the driver bundles: it set
`MACOSX_DEPLOYMENT_TARGET = 10.15`, which Xcode 27 rejects, so Mac2 exited with
code 65 before the session. The patched driver rewrites the target to 12.0 once
per macOS session, before Mac2 starts. After
the patch `xcodebuild` reports `** TEST BUILD SUCCEEDED **`.

Remaining macOS prerequisite (one-time, admin password):

```bash
sudo automationmodetool enable-automationmode-without-authentication
```

Without it WDA builds but the runner fails with “Timed out while enabling
automation mode”. The unified runner fails fast with that instruction when it
detects Automation Mode is disabled.

The driver itself is not in this repository. Clone it, apply the patch, and
install it:

```bash
cd forks
git clone https://github.com/AppiumTestDistribution/appium-flutter-integration-driver
cd appium-flutter-integration-driver
git checkout 941401d
git apply ../0001-macos-wda-deployment-target.patch
npm install --legacy-peer-deps --ignore-scripts
npx tsc
appium driver uninstall flutter-integration
appium driver install --source=local "$PWD"
```

Details: [`forks/README.md`](../forks/README.md).

## 5. Unified suite

[`tool/automation/run.mjs`](../tool/automation/run.mjs) runs one journey over
WebDriver for Android, macOS, and web (Chromium lane). Verified results:

| Lane | Result |
|---|---|
| `--platform android` | **PASSED** — tapped local setup, verified sheet, screenshot |
| `--platform ios` | **PASSED** — headless simulator, tapped local setup, verified sheet, screenshot |
| `--platform web` | **PASSED** — loaded build/web, semantics enabled, verified web fallback, screenshot |
| `--platform macos` | Fails fast until Automation Mode is enabled; WDA build is green |

### Platform coverage

| Platform | Native `integration_test` | Appium unified lane |
|---|---|---|
| Android | ✅ emulator | ✅ |
| iOS | ✅ simulator (`flutter drive`) | ✅ headless simulator |
| macOS | ✅ | ⚠️ blocked on OS Automation Mode auth |
| Linux | ✅ remote host, Xvfb | ⛔ no Appium Linux desktop driver |
| Windows | ✅ local `flutter test` (no CI lane) | ⛔ no Appium Windows Flutter driver |
| Web | ✅ chromedriver | ✅ Chromium lane |

`.github/workflows/self-hosted.yml` runs on the dedicated Linux runner
(labels `self-hosted, Linux, X64, syncter-linux`).
It regenerates FFI/codegen, runs analyze, unit/widget tests, Go tests, the Linux
desktop smoke journey, Android emulator journeys, and builds split release APKs
on every push/PR. macOS, iOS, Windows, and web are **not** part of that workflow:
they need their own self-hosted runners (or manual local runs). Cloud-hosted
runners were removed on 2026-11-15. See
[self-hosted-runner.md](./self-hosted-runner.md) for setup and operation.

The iOS lane also caught a real bug: Darwin initialization was requesting
notification permission at launch. `DarwinInitializationSettings` now disables
all request flags at init and asks only when the first backup is queued.

```bash
node tool/automation/run.mjs --platform android
node tool/automation/run.mjs --platform ios
node tool/automation/run.mjs --platform macos
node tool/automation/run.mjs --platform web --web-url http://127.0.0.1:8090
```

Further notes: [`tool/automation/README.md`](../tool/automation/README.md).

## 6. Recommendation

**Use the unified Appium suite for UI journeys on Android, macOS, and web.** It
runs one journey, one report, one screenshot per platform, and already passes on
Android and web. Android is proven; macOS needs the one-time Automation Mode
command above. Keep native `integration_test` as the fast Dart-level gate:

```bash
cd frontend
flutter test integration_test/smoke_test.dart -d emulator-5554
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/smoke_test.dart -d macos
# web: chromedriver on :4444, Chrome for Testing installed
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/smoke_test.dart -d web-server --web-port=8089 \
  --browser-name=chrome \
  --chrome-binary="$CHROME_BINARY"
```

**Appium is now the primary UI automation layer for this project.** It also
covers the cases native tests cannot:
cross-app flows (OTP from Messages, system settings), permission dialogs, hybrid
WebView/native embedding, tests written outside Dart, multi-device runs, or a
device farm. It works on Android and web today; macOS works once Automation Mode is enabled
(the fork fixes the WDA build, not the OS permission).

**Do not invest in the legacy `appium-flutter-driver`.** It is Appium-3-only,
mobile-only, depends on `flutter_driver` (whose long-term future is still being
discussed), and its screenshot path is already broken on Flutter 3.47.7. Keep it
only if an existing WebDriver suite depends on it.

**Do not bring Patrol back.** The native runner plus the Integration driver cover
its useful surface with less build coupling.

---

## 7. Reproducing the Appium harnesses

Dependencies are dev-only in `frontend/pubspec.yaml`
(`appium_flutter_server`, `flutter_driver`). Appium 3 and the drivers are machine
tools, not app dependencies:

```bash
npm i -g appium@3
appium driver install --source=npm appium-flutter-integration-driver
appium driver install --source=npm appium-flutter-driver   # legacy comparison only
appium driver install mac2                                 # needed for Mac sessions
appium --port 4723 --allow-insecure='*:adb_shell'
```

Build the instrumented entries (Android):

```bash
cd frontend
flutter build apk --debug -t integration_test/appium_test.dart       # Integration driver
flutter build apk --debug -t integration_test/appium_legacy_test.dart # legacy driver
# macOS Integration-driver build:
flutter build macos --debug -t integration_test/appium_mac_test.dart
```

Session capabilities that worked:

```json
{
  "platformName": "Android",
  "appium:automationName": "FlutterIntegration",
  "appium:deviceName": "emulator-5554",
  "appium:app": "/tmp/appium/integration.apk",
  "appium:appPackage": "org.syncter.app",
  "appium:appActivity": ".MainActivity",
  "appium:autoGrantPermissions": true,
  "appium:flutterServerLaunchTimeout": 90000
}
```

```json
{
  "platformName": "Android",
  "appium:automationName": "Flutter",
  "appium:app": "/tmp/appium/legacy.apk",
  "appium:appPackage": "org.syncter.app",
  "appium:appActivity": ".MainActivity"
}
```

Integration-driver finders use WebDriver `using: "text" | "key" | "type" |
"semantics label"`. The legacy driver addresses the **serialized finder as the
element id** (`/element/<byText(...)>/click`), not `findElement`.

Notes:
- Appium reuses an installed app unless it is uninstalled. Switching between the
  integration and legacy APKs without `adb uninstall org.syncter.app` silently
  runs the previous build — this produced a misleading
  `UnimplementedError: get_text is not implemented` during the comparison.
- The Integration driver requires `compileSdk = 37` via `permission_handler`;
  `android.suppressUnsupportedCompileSdk=37` documents the AGP 9.1 gap.
- Web has no Appium Flutter driver. Appium’s Chrome driver can only see the
  accessibility DOM of a canvas app; use the native web run above instead.
