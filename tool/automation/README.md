# Unified Appium automation

One journey, four lanes:

| Lane | Appium driver | App under test |
|---|---|---|
| `android` | `flutter-integration` (forked) | `artifacts/automation/appium-android.apk` |
| `ios` | `flutter-integration` (forked) + XCUITest | `frontend/build/ios/iphonesimulator/Runner.app` |
| `macos` | `flutter-integration` (forked) + Mac2 | `frontend/build/macos/.../Syncter.app` |
| `web` | `chromium` | `frontend/build/web` served over HTTP |

The native lanes use the Appium Flutter Integration Driver (`FlutterIntegration`);
the web lane uses Appium Chromium because no Flutter driver supports web.

## Run

```bash
# Appium 3 on :4723 with the drivers installed (see ../../forks/README.md)
node tool/automation/run.mjs --platform android --device <adb-device-id>
node tool/automation/run.mjs --platform ios --udid <simulator-udid>
node tool/automation/run.mjs --platform macos
```

macOS requires Automation Mode once (the command prompts for your admin
password):

```bash
sudo automationmodetool enable-automationmode-without-authentication
```

> macOS lane status: Mac2 starts, but the Flutter integration server only starts
> inside a Flutter test harness, and `flutter test` on macOS currently fails to
> foreground the app headlessly (`open returned 1`). Until upstream fixes this,
> use the native macOS smoke test (`flutter drive ... smoke_test.dart -d macos`);
> the macOS Appium lane remains experimental.

For web, serve the release build and run the lane:

```bash
(cd frontend/build/web && python3 -m http.server 8090 --bind 127.0.0.1) &
node tool/automation/run.mjs --platform web --web-url http://127.0.0.1:8090
```

The runner auto-detects an installed Chrome-compatible browser: `CHROME_BINARY`,
then `google-chrome` / `chromium` / `chrome` / `helium` on `PATH`, then installed
macOS app bundles via Spotlight. **Helium, Chromium, Edge, and Chrome for Testing
are all valid.** Override explicitly when needed:

```bash
CHROME_BINARY="/path/to/Helium" \
CHROMEDRIVER_BIN="/path/to/chromedriver" \
  node tool/automation/run.mjs --platform web --web-url http://127.0.0.1:8090
```

ChromeDriver must exist on `PATH`, in `CHROMEDRIVER_BIN`, or via
`--chromedriver`. Install a matching driver with `npm i -g chromedriver` (or
`npx @puppeteer/browsers install chromedriver@stable`). Add `--headed` to watch
the run (default is headless).

Screenshots land in `artifacts/automation/<platform>.png`.

## Build the app targets

```bash
cd frontend
flutter build apk --debug -t integration_test/appium_test.dart
cp build/app/outputs/flutter-apk/app-debug.apk \
  ../artifacts/automation/appium-android.apk

flutter build ios --debug --simulator -t integration_test/appium_test.dart
flutter build macos --debug -t integration_test/appium_mac_test.dart
flutter build web --release
```

## Journey

1. Wait for the first-run welcome (`Cloud storage`) or the populated
   `Repositories` screen.
2. First run with local support: tap `Set up`, verify `Create backup location`.
3. First run on web: verify `Not available in the browser.` and `Connect`, then
   open the provider list (`Google Drive`).
4. Populated shell: verify `Home`, `Backup`, `Restore`.
5. Capture a screenshot and exit non-zero on failure.

## Environment

| Variable | Default | Purpose |
|---|---|---|
| `APPIUM_URL` | `http://127.0.0.1:4723` | Appium server |
| `CHROME_BINARY` | auto-detected | Web lane browser (Chrome, Chromium, Helium, Edge) |
| `CHROMEDRIVER_BIN` | `chromedriver` on PATH | Web lane driver |
| `CHROME_HEADED` | `0` | Set to `1` for a visible browser |
| `ANDROID_DEVICE` | first connected device | Android lane device |
| `IOS_UDID` / `IOS_VERSION` | Appium default | iOS simulator selection |
| `ADB` | `adb` on PATH | Android device discovery |

`--app`, `--device`, `--udid`, `--chrome-binary`, `--chromedriver`, and
`--headed` override the corresponding settings for one run.

Notes:
- Helium reports a product version (`0.20.x`), not its Chromium version; the
  runner pins the driver and disables the build check, so Helium is treated as a
  valid Chrome.
- Flutter web enables semantics lazily; the runner activates
  `flt-semantics-placeholder` until the semantics tree appears.
- Switching instrumented APKs between drivers may require
  `adb uninstall org.syncter.app` so Appium does not reuse a stale build.
