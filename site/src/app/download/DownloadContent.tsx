'use client';

import { useState, useSyncExternalStore } from 'react';
import {
  Check,
  Copy,
  Laptop,
  LayoutDashboard,
  LayoutGrid,
  Package,
  ScanFace,
  Server,
  type LucideIcon,
} from 'lucide-react';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { SiteButton } from '@/components/SiteButton';
import { SiteShell } from '@/components/SiteShell';
import { DOWNLOAD_BUILD, DOWNLOAD_RELEASE_DATE, DOWNLOAD_VERSION, DOWNLOAD_VERSION_LINE } from '@/lib/download-facts';

type Os = 'macos' | 'windows' | 'linux' | 'ios' | 'android';

type Platform = {
  key: Os | 'web';
  name: string;
  sub: string;
  role: 'device' | 'cloud' | 'violet' | 'green';
  icon: LucideIcon;
};

const PLATFORMS: Platform[] = [
  { key: 'macos', name: 'macOS', sub: 'Native app', role: 'device', icon: Laptop },
  { key: 'windows', name: 'Windows', sub: 'Native app', role: 'cloud', icon: LayoutGrid },
  { key: 'linux', name: 'Linux', sub: 'Native app', role: 'violet', icon: Server },
  { key: 'ios', name: 'iOS', sub: 'App Store', role: 'device', icon: ScanFace },
  { key: 'android', name: 'Android', sub: 'Play Store · APK', role: 'green', icon: Package },
  { key: 'web', name: 'Web', sub: 'Standalone · embedded', role: 'cloud', icon: LayoutDashboard },
];

const OS_NAMES: Record<Os, string> = {
  macos: 'macOS',
  windows: 'Windows',
  linux: 'Linux',
  ios: 'iOS',
  android: 'Android',
};

const REQUIREMENTS: Array<[string, string]> = [
  ['macOS', 'macOS 13.5 or later'],
  ['Windows', 'Windows x86_64 · minimum version to be announced'],
  ['Linux', 'Linux x86_64 · distribution requirements to be announced'],
  ['iOS', 'iOS 15 or later'],
  ['Android', 'Android 7.0 or later (API 24)'],
  ['Web', 'Chrome, Safari, Firefox or Edge · minimum versions to be announced'],
];

const CLI_NOTE =
  'Bundled with the desktop app. On macOS and Linux, syncter install symlinks the CLI into /usr/local/bin or ~/.local/bin. On Windows, add the bin folder to PATH.';

const CHECK_LINE =
  'Pre-release builds are not distribution-signed yet: macOS builds are ad-hoc signed, Android release APKs use the debug key until an upload key is configured, and iOS distribution signing is not set up. No checksums are published yet.';

const CLI_LINES = ['$ syncter install', '$ syncter status'];

function detectOs(): Os | null {
  if (typeof navigator === 'undefined') return null;
  const ua = navigator.userAgent || '';
  const platform = (navigator as Navigator & { userAgentData?: { platform?: string } }).userAgentData?.platform || '';
  const source = `${ua} ${platform}`;
  if (/iPhone|iPad|iPod/i.test(source)) return 'ios';
  if (/Android/i.test(source)) return 'android';
  if (/Macintosh|Mac OS X/i.test(source)) {
    if (navigator.maxTouchPoints > 1 && /Macintosh/i.test(ua)) return 'ios';
    return 'macos';
  }
  if (/Win/i.test(source)) return 'windows';
  if (/Linux|X11/i.test(source)) return 'linux';
  return null;
}

function PlatformTile({ icon: Icon, role }: { icon: LucideIcon; role: string }) {
  return (
    <span className={`dl-tile dl-tile-${role}`} aria-hidden>
      <Icon width={24} height={24} strokeWidth={2} />
    </span>
  );
}

function CliCopy({ compact = false }: { compact?: boolean }) {
  const [copied, setCopied] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText('syncter install');
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      // The code stays selectable when the clipboard API is unavailable.
    }
  }

  return (
    <div className={`dl-code${compact ? ' dl-code-compact' : ''}`}>
      {!compact ? (
        <div className="dl-code-head">
          <span className="dl-mono-cap">TERMINAL</span>
          <button type="button" className="dl-copy" onClick={copy} aria-label="Copy syncter install command">
            {copied ? <Check aria-hidden width={13} height={13} /> : <Copy aria-hidden width={13} height={13} />}
            <span>{copied ? 'Copied' : 'Copy'}</span>
          </button>
        </div>
      ) : null}
      <div className="dl-code-lines">
        {CLI_LINES.map((line) => (
          <div key={line} className="dl-code-line">
            <span className="dl-code-prompt">$</span> {line.slice(2)}
          </div>
        ))}
        <div className="dl-code-comment">same engine, same encrypted vault</div>
      </div>
    </div>
  );
}

const subscribeOs = () => () => {};

function detectOsServer(): Os | null {
  return null;
}

export function DownloadContent() {
  const detected = useSyncExternalStore(subscribeOs, detectOs, detectOsServer);

  const leadName = detected ? OS_NAMES[detected] : 'Your device';
  const leadSub = detected
    ? `${OS_NAMES[detected]} detected from this browser.`
    : 'Pick the platform that matches this device.';
  const leadRole = detected
    ? ({
        macos: 'device',
        windows: 'cloud',
        linux: 'violet',
        ios: 'device',
        android: 'green',
      } as const)[detected]
    : 'device';
  const LeadIcon = detected ? PLATFORMS.find((p) => p.key === detected)?.icon ?? Laptop : Laptop;

  return (
    <SiteShell>
      <div className="site-container dl-page">
        <section className="dl-hero" aria-labelledby="dl-title">
          <div className="dl-hero-copy">
            <p className="site-kicker site-kicker-cloud">DOWNLOAD</p>
            <h1 id="dl-title" className="site-h1 dl-h1">
              Download Syncter.
            </h1>
            <p className="site-lede dl-lede">
              Syncter is an encrypted backup client for the storage you already trust. Recover a version on
              native desktop and mobile; web recovery is browser-safe.
            </p>
            <div className="dl-lead dl-glow">
              <DotGlow
                role={leadRole}
                width={640}
                height={196}
                cx={70}
                cy={70}
                radius={150}
                className="glow-desktop"
              />
              <DotGlow
                role={leadRole}
                width={342}
                height={206}
                cx={50}
                cy={50}
                radius={120}
                className="glow-mobile"
              />
              <p className={`site-kicker dl-lead-kicker site-kicker-${leadRole}`}>
                {detected ? 'DETECTED · YOUR DEVICE' : 'YOUR DEVICE'}
              </p>
              <div className="dl-lead-row">
                <span className={`dl-tile dl-tile-${leadRole}`} aria-hidden>
                  <LeadIcon width={24} height={24} strokeWidth={2} />
                </span>
                <div>
                  <p className="dl-lead-name">{leadName}</p>
                  <p className="dl-lead-sub">{leadSub}</p>
                </div>
              </div>
              <div className="dl-lead-actions">
                <SiteButton label="Get early access" size="md" />
                <span className="dl-mono-version">{DOWNLOAD_VERSION_LINE}</span>
              </div>
            </div>
          </div>
          <div className="dl-hero-art">
            <div className="dl-art-card dl-glow">
              <DotGlow role="cloud" width={588} height={440} cx={294} cy={220} radius={280} />
              <SiteArt subject="devices" className="dl-art" />
              <p className="site-cap dl-art-cap">ONE APP · NATIVE DESKTOP AND MOBILE</p>
            </div>
          </div>
        </section>

        <section className="dl-section" aria-labelledby="dl-platforms-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">ALL PLATFORMS</p>
          <h2 id="dl-platforms-title" className="site-h2 dl-h2">
            Pick your platform.
          </h2>
          <div className="dl-grid">
            {PLATFORMS.map((platform) => {
              const isDetected = detected === platform.key;
              return (
                <article
                  key={platform.key}
                  className={`dl-card${isDetected ? ' dl-card-detected dl-glow' : ''}`}
                >
                  {isDetected ? (
                    <>
                      <DotGlow
                        role="device"
                        width={416}
                        height={96}
                        cx={60}
                        cy={48}
                        radius={120}
                        className="glow-desktop"
                      />
                      <DotGlow
                        role="device"
                        width={342}
                        height={78}
                        cx={44}
                        cy={39}
                        radius={90}
                        className="glow-mobile"
                      />
                    </>
                  ) : null}
                  <div className="dl-card-main">
                    <PlatformTile icon={platform.icon} role={platform.role} />
                    <div className="dl-card-copy">
                      <h3 className="dl-card-name">{platform.name}</h3>
                      {isDetected ? (
                        <p className="dl-card-detect">
                          <span className="site-cap dl-detect-tag">DETECTED</span>
                          <span className="dl-card-sub">{platform.sub} · Coming soon</span>
                        </p>
                      ) : (
                        <p className="dl-card-sub">{platform.sub} · Coming soon</p>
                      )}
                    </div>
                  </div>
                  <SiteButton
                    label="Get early access"
                    size="sm"
                    kind={isDetected ? 'primary' : 'secondary'}
                    className="dl-card-btn"
                  />
                </article>
              );
            })}
          </div>
        </section>

        <section className="dl-section" aria-labelledby="dl-release-title">
          <div className="dl-rule" aria-hidden />
          <p className="site-kicker site-kicker-cloud">RELEASE</p>
          <h2 id="dl-release-title" className="site-h2 dl-h2">
            Version, requirements and the CLI.
          </h2>
          <div className="dl-release-grid">
            <article className="dl-panel dl-panel-release">
              <h3 className="dl-panel-title">Current release</h3>
              <div className="dl-release-meta">
                <div>
                  <p className="dl-label">VERSION</p>
                  <p className="dl-value">{`${DOWNLOAD_VERSION} (pre-release, build ${DOWNLOAD_BUILD})`}</p>
                </div>
                <div>
                  <p className="dl-label">RELEASE DATE</p>
                  <p className="dl-value">{DOWNLOAD_RELEASE_DATE}</p>
                </div>
              </div>
              <div className="dl-hairline" aria-hidden />
              <p className="dl-label">CHECKSUM &amp; SIGNATURE</p>
              <p className="dl-panel-body">{CHECK_LINE}</p>
            </article>

            <article className="dl-panel dl-panel-req">
              <h3 className="dl-panel-title">System requirements</h3>
              <dl className="dl-req-list">
                {REQUIREMENTS.map(([name, req]) => (
                  <div className="dl-req-row" key={name}>
                    <dt>{name}</dt>
                    <dd>{req}</dd>
                  </div>
                ))}
              </dl>
            </article>

            <article className="dl-panel dl-panel-cli">
              <h3 className="dl-panel-title">Syncter CLI</h3>
              <p className="dl-panel-sub">Bundled with desktop</p>
              <CliCopy />
              <p className="dl-panel-body dl-cli-note">{CLI_NOTE}</p>
            </article>
          </div>
        </section>
      </div>
    </SiteShell>
  );
}
