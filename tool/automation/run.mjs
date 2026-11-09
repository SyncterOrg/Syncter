#!/usr/bin/env node
// Unified Appium journey for Syncter.
//
//   node tool/automation/run.mjs --platform android
//   node tool/automation/run.mjs --platform macos
//   node tool/automation/run.mjs --platform web --web-url http://127.0.0.1:8090
//
// Android/macOS use appium-flutter-integration-driver (FlutterIntegration).
// Web uses Appium's Chromium driver against Flutter's semantics tree, because
// no Flutter driver supports web.
//
// Prerequisites: Appium 3 on :4723, drivers installed (see README), the
// instrumented app built (Android target: integration_test/appium_test.dart;
// macOS target: integration_test/appium_mac_test.dart), and — on macOS 15+ —
// Automation Mode enabled for the current user.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import process from 'node:process';

const ROOT = path.resolve(import.meta.dirname, '../..');
const APPIUM = process.env.APPIUM_URL ?? 'http://127.0.0.1:4723';
const ARTIFACTS = path.join(ROOT, 'artifacts', 'automation');

const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const [key, value] = process.argv[i].replace(/^--/, '').split('=');
  args.set(key, value ?? process.argv[++i] ?? 'true');
}

const platform = args.get('platform') ?? 'android';
const appiumUrl = args.get('appium') ?? APPIUM;
const timeoutMs = Number(args.get('timeout') ?? 120_000);

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function call(method, endpoint, body) {
  const response = await fetch(`${appiumUrl}${endpoint}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(
      `${method} ${endpoint} -> ${response.status}: ${JSON.stringify(payload).slice(0, 1200)}`,
    );
  }
  return payload.value;
}

const isWindows = process.platform === 'win32';
const isMac = process.platform === 'darwin';

function commandPath(command) {
  try {
    const locator = isWindows ? 'where' : 'which';
    const output = execFileSync(locator, [command], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    return output.split(/\r?\n/).map((line) => line.trim()).find(Boolean) ?? null;
  } catch {
    return null;
  }
}

function macAppBinary(bundleId, executable) {
  if (!isMac) return null;
  try {
    const found = execFileSync('mdfind', [`kMDItemCFBundleIdentifier == '${bundleId}'`], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    })
      .split('\n')
      .map((line) => line.trim())
      .find(Boolean);
    if (!found) return null;
    const binary = path.join(found, 'Contents', 'MacOS', executable);
    return fs.existsSync(binary) ? binary : null;
  } catch {
    return null;
  }
}

/**
 * Chrome-compatible browser: explicit env, then PATH, then installed macOS
 * app bundles discovered by Spotlight. Helium is a valid Chrome.
 */
function findBrowser() {
  const explicit = process.env.CHROME_BINARY ?? args.get('chrome-binary');
  if (explicit) {
    if (!fs.existsSync(explicit)) {
      throw new Error(`CHROME_BINARY does not exist: ${explicit}`);
    }
    return explicit;
  }

  const names = isWindows
    ? ['chrome.exe', 'helium.exe', 'chromium.exe']
    : [
        'google-chrome',
        'google-chrome-stable',
        'chromium',
        'chromium-browser',
        'chrome',
        'helium',
      ];
  for (const name of names) {
    const found = commandPath(name);
    if (found) return found;
  }

  const bundles = [
    ['com.google.Chrome', 'Google Chrome'],
    ['org.chromium.Chromium', 'Chromium'],
    ['net.imput.helium', 'Helium'],
    ['com.microsoft.edgemac', 'Microsoft Edge'],
  ];
  for (const [bundleId, executable] of bundles) {
    const found = macAppBinary(bundleId, executable);
    if (found) return found;
  }
  return null;
}

function findChromedriver() {
  return (
    process.env.CHROMEDRIVER_BIN ??
    args.get('chromedriver') ??
    commandPath('chromedriver')
  );
}

function firstAndroidDevice() {
  const adb = process.env.ADB ?? commandPath('adb');
  if (!adb) return null;
  try {
    const output = execFileSync(adb, ['devices'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    return (
      output
        .split('\n')
        .slice(1)
        .map((line) => line.trim())
        .find((line) => line.endsWith('\tdevice'))
        ?.split('\t')[0] ?? null
    );
  } catch {
    return null;
  }
}

function findAndroidApp() {
  const candidates = [
    path.join(ARTIFACTS, 'appium-android.apk'),
    path.join(ROOT, 'frontend/build/app/outputs/flutter-apk/app-debug.apk'),
    path.join(ROOT, 'frontend/build/app/outputs/flutter-apk/app-release.apk'),
  ];
  const found = candidates.find((candidate) => fs.existsSync(candidate));
  if (!found) {
    throw new Error(
      'No Android APK found. Build integration_test/appium_test.dart or pass --app.',
    );
  }
  return found;
}

function capabilitiesFor(target) {
  if (target === 'android') {
    return {
      capabilities: {
        alwaysMatch: {
          platformName: 'Android',
          'appium:automationName': 'FlutterIntegration',
          'appium:deviceName':
            args.get('device') ??
            process.env.ANDROID_DEVICE ??
            firstAndroidDevice() ??
            'Android',
          'appium:app': args.get('app') ?? findAndroidApp(),
          'appium:appPackage': 'org.syncter.app',
          'appium:appActivity': '.MainActivity',
          'appium:autoGrantPermissions': true,
          'appium:newCommandTimeout': 300,
          'appium:flutterServerLaunchTimeout': 90_000,
          'appium:flutterElementWaitTimeout': 20_000,
        },
      },
    };
  }

  if (target === 'ios') {
    return {
      capabilities: {
        alwaysMatch: {
          platformName: 'iOS',
          'appium:automationName': 'FlutterIntegration',
          'appium:deviceName': args.get('device') ?? 'iPhone',
          ...(args.get('udid') ?? process.env.IOS_UDID
            ? { 'appium:udid': args.get('udid') ?? process.env.IOS_UDID }
            : {}),
          ...(args.get('os-version') ?? process.env.IOS_VERSION
            ? {
                'appium:platformVersion':
                  args.get('os-version') ?? process.env.IOS_VERSION,
              }
            : {}),
          'appium:isHeadless': true,
          'appium:app':
            args.get('app') ??
            path.join(ROOT, 'frontend/build/ios/iphonesimulator/Runner.app'),
          'appium:newCommandTimeout': 300,
          'appium:flutterServerLaunchTimeout': 90_000,
          'appium:flutterElementWaitTimeout': 20_000,
        },
      },
    };
  }

  if (target === 'macos') {
    return {
      capabilities: {
        alwaysMatch: {
          platformName: 'Mac',
          'appium:automationName': 'FlutterIntegration',
          'appium:app':
            args.get('app') ??
            path.join(
              ROOT,
              'frontend/build/macos/Build/Products/Debug/Syncter.app',
            ),
          'appium:newCommandTimeout': 300,
          'appium:flutterServerLaunchTimeout': 90_000,
          'appium:flutterElementWaitTimeout': 20_000,
        },
      },
    };
  }

  if (target === 'web') {
    const binary = findBrowser();
    if (!binary) {
      throw new Error(
        'No Chrome-compatible browser found. Set CHROME_BINARY to Chrome, Chromium, Helium, or Edge.',
      );
    }
    const chromedriver = findChromedriver();
    if (!chromedriver) {
      throw new Error(
        'No ChromeDriver found. Install it (for example `npm i -g chromedriver`) or set CHROMEDRIVER_BIN.',
      );
    }
    const headed = args.has('headed') || process.env.CHROME_HEADED === '1';
    const hostPlatform = isMac
      ? 'mac'
      : isWindows
      ? 'windows'
      : 'linux';
    return {
      capabilities: {
        alwaysMatch: {
          platformName: hostPlatform,
          browserName: 'chrome',
          'appium:automationName': 'chromium',
          'appium:newCommandTimeout': 300,
          // Helium reports a product version (0.20.x) rather than its Chromium
          // version, so pin the driver and skip its build check.
          'appium:executable': chromedriver,
          'appium:autodownloadEnabled': false,
          'appium:disableBuildCheck': true,
          'goog:chromeOptions': {
            binary,
            args: [
              ...(headed ? [] : ['--headless=new']),
              '--no-sandbox',
              '--disable-gpu',
              '--force-renderer-accessibility',
              '--window-size=1440,900',
            ],
          },
        },
      },
    };
  }

  throw new Error(
    `Unknown platform '${target}' (use android|ios|macos|web)`,
  );
}

/** Flutter native lanes: find by Flutter text. */
async function findNativeText(session, text) {
  return call('POST', `/session/${session}/element`, {
    using: 'text',
    value: text,
  });
}

/** Web lane: enable Flutter's semantics tree via its placeholder. */
async function enableWebSemantics(session) {
  // Let the Flutter bootstrap finish swapping the document before probing.
  await sleep(4000);
  for (let attempt = 0; attempt < 60; attempt += 1) {
    let state;
    try {
      state = await call('POST', `/session/${session}/execute/sync`, {
      script: `
        const placeholder = document.querySelector('flt-semantics-placeholder');
        if (placeholder) placeholder.click();
        const host = document.querySelector('flt-semantics-host');
        return {
          count: host ? host.querySelectorAll('flt-semantics').length : 0,
          placeholder: !!placeholder,
        };
      `,
        args: [],
      });
    } catch {
      // Navigation can briefly destroy the execution context.
      await sleep(500);
      continue;
    }
    if (attempt === 0 || attempt === 10 || attempt === 30) {
      console.log(
        `[web] semantics nodes: ${state.count} (placeholder: ${state.placeholder})`,
      );
    }
    if (state.count > 0) {
      await sleep(750);
      return;
    }
    await sleep(500);
  }
  throw new Error('Flutter web semantics never became available');
}

const WEB_FIND = `
  const target = arguments[0];
  const hasLine = (value) =>
    (value || '')
      .split(String.fromCharCode(10))
      .map((line) => line.trim())
      .includes(target);
  const nodes = Array.from(document.querySelectorAll('flt-semantics'));
  const node = nodes.find((el) => {
    const label = el.getAttribute('aria-label');
    if (label && (label.trim() === target || hasLine(label))) return true;
    const text = el.textContent || '';
    return text.trim() === target || hasLine(text);
  });
`;

async function webHasText(session, text) {
  return call('POST', `/session/${session}/execute/sync`, {
    script: `${WEB_FIND} return !!node;`,
    args: [text],
  });
}

/** Web: activate the Flutter semantics node, not its inner text span. */
async function tapWebText(session, text) {
  const clicked = await call('POST', `/session/${session}/execute/sync`, {
    script: `${WEB_FIND} if (!node) return false; node.click(); return true;`,
    args: [text],
  });
  if (!clicked) throw new Error(`Web semantics node not found: ${text}`);
}

async function ensureText(session, text, target) {
  if (target === 'web') {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (await webHasText(session, text)) return;
      await sleep(1000);
    }
    throw new Error(`Web text not found: ${text}`);
  }
  await findText(session, text, target);
}

async function findText(session, text, target) {
  const deadline = Date.now() + timeoutMs;
  let lastError;
  while (Date.now() < deadline) {
    try {
      return target === 'web'
        ? await findWebText(session, text)
        : await findNativeText(session, text);
    } catch (error) {
      lastError = error;
      await sleep(1000);
    }
  }
  throw lastError;
}

async function hasText(session, text, target, budgetMs = 4000) {
  if (target === 'web') {
    const deadline = Date.now() + budgetMs;
    while (Date.now() < deadline) {
      if (await webHasText(session, text)) return true;
      await sleep(500);
    }
    return false;
  }
  try {
    await Promise.race([
      findText(session, text, target),
      sleep(budgetMs).then(() => {
        throw new Error('not found');
      }),
    ]);
    return true;
  } catch {
    return false;
  }
}

const elementId = (element) =>
  element['element-6066-11e4-a52e-4f735466cecf'] ?? element.ELEMENT;

async function tap(session, element) {
  await call('POST', `/session/${session}/element/${elementId(element)}/click`, {});
}

/** Web: activate the Flutter semantics node, not its inner text span. */
async function saveScreenshot(session, target) {
  fs.mkdirSync(ARTIFACTS, { recursive: true });
  try {
    const base64 = await call('GET', `/session/${session}/screenshot`);
    const file = path.join(ARTIFACTS, `${target}.png`);
    fs.writeFileSync(file, Buffer.from(base64, 'base64'));
    return file;
  } catch (error) {
    return `screenshot failed: ${error.message.split(String.fromCharCode(10))[0]}`;
  }
}

function assertMacAutomationMode() {
  if (platform !== 'macos' || args.has('force')) return;
  try {
    const status = execFileSync('automationmodetool', ['status'], {
      encoding: 'utf8',
    });
    const lower = status.toLowerCase();
    // The mode starts disabled and is enabled on demand. It is only a blocker
    // when macOS also insists on interactive authentication.
    const requiresAuthentication =
      lower.includes('requires user authentication') &&
      !lower.includes('does not require user authentication');
    if (lower.includes('automation mode is disabled') && requiresAuthentication) {
      throw new Error(
        'macOS requires authentication to enable Automation Mode. Run once with an admin password:\n' +
          '  sudo automationmodetool enable-automationmode-without-authentication\n' +
          'Then rerun this command (or pass --force to try anyway).',
      );
    }
  } catch (error) {
    if (error.message.includes('Automation Mode is disabled')) throw error;
    // Tool missing: let the session attempt decide.
  }
}

async function run() {
  assertMacAutomationMode();
  const capabilities = capabilitiesFor(platform);
  const sessionInfo = await call('POST', '/session', capabilities);
  const session = sessionInfo.sessionId ?? sessionInfo['sessionId'];
  console.log(`[${platform}] session ${session}`);

  const summary = { platform, steps: [], screenshot: null, status: 'FAILED' };
  try {
    if (platform === 'web') {
      const url = args.get('web-url') ?? 'http://127.0.0.1:8090';
      await call('POST', `/session/${session}/url`, { url });
      await enableWebSemantics(session);
      summary.steps.push(`loaded ${url}`);
      summary.screenshot = path.relative(ROOT, await saveScreenshot(session, `${platform}-startup`));
    }

    const firstRun =
      (await hasText(session, 'Cloud storage', platform)) ||
      !(await hasText(session, 'Repositories', platform));

    if (firstRun) {
      await ensureText(session, 'Cloud storage', platform);
      const local = await hasText(session, 'Set up', platform);
      if (local) {
        if (platform === 'web') {
          await tapWebText(session, 'Set up');
        } else {
          await tap(session, await findText(session, 'Set up', platform));
        }
        summary.steps.push('tapped Set up (this device)');
        await ensureText(session, 'Create backup location', platform);
        summary.steps.push('verified Create backup location');
      } else {
        await ensureText(session, 'Not available in the browser.', platform);
        await ensureText(session, 'Connect', platform);
        await tapWebText(session, 'Cloud storage');
        await ensureText(session, 'Google Drive', platform);
        summary.steps.push('verified web fallback and provider list');
      }
    } else {
      for (const label of ['Home', 'Backup', 'Restore']) {
        await ensureText(session, label, platform);
      }
      summary.steps.push('verified populated shell (Home/Backup/Restore)');
    }

    summary.screenshot = path.relative(ROOT, await saveScreenshot(session, platform));
    summary.status = 'PASSED';
  } finally {
    await call('DELETE', `/session/${session}`).catch(() => {});
  }
  console.log(JSON.stringify(summary, null, 2));
  if (summary.status !== 'PASSED') process.exitCode = 1;
}

run().catch((error) => {
  console.error(`[${platform}] FAILED: ${error.message}`);
  process.exitCode = 1;
});
