'use client';

import { useState, useSyncExternalStore, type ReactNode } from 'react';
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
import { Container, Kicker, Lede, SectionHead } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import { DOWNLOAD_BUILD, DOWNLOAD_RELEASE_DATE, DOWNLOAD_VERSION, DOWNLOAD_VERSION_LINE } from '@/lib/download-facts';
import { ROLE_TEXT, ROLE_TILE } from '@/lib/roles';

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

const CLI_LINES = ['syncter install', 'syncter status'];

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

function CliCopy() {
  const [copied, setCopied] = useState(false);
  const Icon = copied ? Check : Copy;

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
    <div className="panel mt-3 overflow-hidden rounded-[14px]">
      <div className="flex h-10.5 items-center justify-between border-b border-line px-4 max-tablet:hidden">
        <span className="font-mono text-[9.5px] tracking-[1.3px] text-muted">TERMINAL</span>
        <button
          type="button"
          onClick={copy}
          aria-label="Copy syncter install command"
          className="inline-flex h-6.5 cursor-pointer items-center gap-1.5 rounded-lg px-2.5 font-mono text-[10px] text-muted inset-ring inset-ring-line hover:text-ink pointer-coarse:min-h-11"
        >
          <Icon aria-hidden width={13} height={13} />
          <span>{copied ? 'Copied' : 'Copy'}</span>
        </button>
      </div>
      <div className="px-4.5 pt-3.5 pb-4 font-mono text-[12px]/[1.75] text-ink max-tablet:px-3.5 max-tablet:pb-3.5 max-tablet:text-[11px]">
        {CLI_LINES.map((line) => (
          <div key={line}>
            <span className="text-faint">$</span> {line}
          </div>
        ))}
        <div className="mt-2 text-[10.5px] text-faint">same engine, same encrypted vault</div>
      </div>
    </div>
  );
}

const subscribeOs = () => () => {};

function detectOsServer(): Os | null {
  return null;
}

const TILE = 'inline-flex size-11.5 flex-none items-center justify-center rounded-[13px] text-white max-tablet:rounded-[11px]';
const LABEL = 'font-mono text-[9px] tracking-[0.6px] text-subtle uppercase';

function PlatformCard({ platform, detected }: { platform: Platform; detected: boolean }) {
  const Icon = platform.icon;
  const sub = `${platform.sub} · Coming soon`;
  return (
    <article className="panel relative isolate flex min-h-24 items-center justify-between gap-3 overflow-hidden px-4.5 py-4 max-tablet:min-h-19.5 max-tablet:gap-2 max-tablet:px-3.5 max-tablet:py-2.5 max-[361px]:p-2.5">
      {detected ? (
        <>
          <DotGlow role="device" width={416} cx={60} cy={48} radius={120} className="max-tablet:hidden" />
          <DotGlow role="device" width={342} cx={44} cy={39} radius={90} className="tablet:hidden" />
        </>
      ) : null}
      <div className="flex min-w-0 items-center gap-4 max-tablet:gap-2.5">
        <span aria-hidden className={`${TILE} max-tablet:size-9.5 ${ROLE_TILE[platform.role]}`}>
          <Icon width={24} height={24} strokeWidth={2} />
        </span>
        <div className="min-w-0">
          <h3 className="text-[18px]/[1.2] font-[650] tracking-[-0.3px] max-tablet:text-[15px]">{platform.name}</h3>
          <p className="mt-[5px] flex flex-wrap items-center gap-x-2.5 gap-y-1.5 text-[10.5px]/[1.35] text-muted max-tablet:mt-[3px] max-tablet:gap-x-1.5 max-tablet:gap-y-1 max-tablet:text-[11px]">
            {detected ? <span className="caps text-[8.5px]/[1.2] tracking-[1.3px] text-device">Detected</span> : null}
            <span>{sub}</span>
          </p>
        </div>
      </div>
      <SiteButton size="card" kind={detected ? 'primary' : 'secondary'} />
    </article>
  );
}

function Panel({ title, className = '', children }: { title: string; className?: string; children: ReactNode }) {
  return (
    <article className={`panel flex min-h-76 flex-col p-6 max-tablet:min-h-0 max-tablet:p-5 ${className}`}>
      <h3 className="text-[16px]/[1.3] font-semibold">{title}</h3>
      {children}
    </article>
  );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="max-tablet:min-w-0 max-tablet:flex-1">
      <p className={LABEL}>{label}</p>
      <p className="mt-1.5 text-[14px]/[1.35]">{children}</p>
    </div>
  );
}

export function DownloadContent() {
  const detected = useSyncExternalStore(subscribeOs, detectOs, detectOsServer);

  const lead = PLATFORMS.find((platform) => platform.key === detected);
  const leadRole = lead?.role ?? 'device';
  const LeadIcon = lead?.icon ?? Laptop;

  return (
    <SiteShell>
      <Container className="pt-9 pb-17.5 max-tablet:pt-4 max-tablet:pb-13.5">
        <section
          aria-labelledby="dl-title"
          className="grid grid-cols-[640px_588px] items-start gap-x-17 max-board:grid-cols-1 max-board:gap-9 max-tablet:gap-0"
        >
          <div>
            <Kicker>Download</Kicker>
            <h1
              id="dl-title"
              className="mt-3 max-w-160 text-[56px]/[1.06] font-[650] tracking-[-2.6px] max-tablet:text-[36px] max-tablet:tracking-[-1.6px]"
            >
              Download Syncter.
            </h1>
            <Lede className="mt-5 max-w-145 max-tablet:mt-4">
              Syncter is an encrypted backup client for the storage you already trust. Recover a version on
              native desktop and mobile; web recovery is browser-safe.
            </Lede>
            <div className="panel relative isolate mt-8.5 min-h-49 max-w-160 overflow-hidden px-7 py-6 max-tablet:mt-6.5 max-tablet:min-h-51.5 max-tablet:p-5 max-[361px]:p-4">
              <DotGlow role={leadRole} width={640} cx={70} cy={70} radius={150} className="max-tablet:hidden" />
              <DotGlow role={leadRole} width={342} cx={50} cy={50} radius={120} className="tablet:hidden" />
              <p className={`caps text-[9.5px] max-tablet:text-[10px] max-tablet:tracking-[1.3px] ${ROLE_TEXT[leadRole]}`}>
                {lead ? 'Detected · your device' : 'Your device'}
              </p>
              <div className="mt-3.5 flex items-center gap-3.5 max-tablet:mt-3 max-tablet:gap-3">
                <span aria-hidden className={`${TILE} max-tablet:size-10 ${ROLE_TILE[leadRole]}`}>
                  <LeadIcon width={24} height={24} strokeWidth={2} />
                </span>
                <div>
                  <p className="text-[24px]/[1.15] font-[650] tracking-[-0.5px] max-tablet:text-[20px] max-tablet:tracking-[-0.4px]">
                    {lead?.name ?? 'Your device'}
                  </p>
                  <p className="mt-1 text-[12.5px] text-muted max-tablet:text-[12px]">
                    {lead ? `${lead.name} detected from this browser.` : 'Pick the platform that matches this device.'}
                  </p>
                </div>
              </div>
              <div className="mt-3.5 flex items-center gap-5 max-tablet:mt-4 max-tablet:flex-col max-tablet:items-stretch max-tablet:gap-2.5">
                <SiteButton className="w-59 max-tablet:h-11.5 max-tablet:w-full" />
                <span className="font-mono text-[10.5px] text-muted max-tablet:text-[11px]">{DOWNLOAD_VERSION_LINE}</span>
              </div>
            </div>
          </div>
          <div className="panel relative isolate flex h-110 flex-col items-center overflow-hidden px-6 pt-6 pb-10 max-desktop:max-w-147 max-tablet:hidden">
            <DotGlow role="cloud" width={588} cx={294} cy={220} radius={280} />
            <SiteArt subject="devices" className="w-90" />
            <p className="caps mt-auto text-center text-[9.5px]/[1.2] tracking-[1.3px] text-muted">
              One app · native desktop and mobile
            </p>
          </div>
        </section>

        <section className="mt-20 max-tablet:mt-13.5" aria-labelledby="dl-platforms-title">
          <SectionHead id="dl-platforms-title" kicker="All platforms">
            Pick your platform.
          </SectionHead>
          <div className="mt-8.5 grid grid-cols-3 gap-x-6 gap-y-5 max-desktop:grid-cols-2 max-tablet:mt-5.5 max-tablet:grid-cols-1 max-tablet:gap-2.5">
            {PLATFORMS.map((platform) => (
              <PlatformCard key={platform.key} platform={platform} detected={platform.key === detected} />
            ))}
          </div>
        </section>

        <section className="mt-20 max-tablet:mt-13.5" aria-labelledby="dl-release-title">
          <SectionHead id="dl-release-title" kicker="Release">
            Version, requirements and the CLI.
          </SectionHead>
          <div className="mt-8.5 grid grid-cols-[minmax(0,408fr)_minmax(0,408fr)_minmax(0,432fr)] items-stretch gap-6 max-desktop:grid-cols-2 max-laptop:grid-cols-1 max-tablet:mt-5.5 max-tablet:gap-4">
            <Panel title="Current release">
              <div className="mt-6.5 flex flex-col gap-4.5 max-tablet:mt-4 max-tablet:flex-row max-tablet:gap-0">
                <Fact label="Version">{`${DOWNLOAD_VERSION} (pre-release, build ${DOWNLOAD_BUILD})`}</Fact>
                <Fact label="Release date">{DOWNLOAD_RELEASE_DATE}</Fact>
              </div>
              <div aria-hidden className="mt-4.5 mb-4 h-px bg-line max-tablet:mt-4 max-tablet:mb-3.5" />
              <p className={LABEL}>Checksum &amp; signature</p>
              <p className="mt-2.5 text-[12px]/[1.5] text-muted max-tablet:text-[12.5px]">{CHECK_LINE}</p>
            </Panel>

            <Panel title="System requirements">
              <dl className="mt-3.5 max-tablet:mt-2.5">
                {REQUIREMENTS.map(([name, requirement]) => (
                  <div
                    key={name}
                    className="grid grid-cols-[104px_minmax(0,1fr)] items-start gap-2 border-line py-2 not-last:border-b max-tablet:grid-cols-[80px_minmax(0,1fr)] max-tablet:py-[7px]"
                  >
                    <dt className="font-mono text-[10.5px] text-muted">{name}</dt>
                    <dd className="text-[11.5px]/[1.35] text-ink max-tablet:text-[12px]">{requirement}</dd>
                  </div>
                ))}
              </dl>
            </Panel>

            <Panel title="Syncter CLI" className="max-desktop:col-span-full">
              <p className="mt-1 text-[11.5px] text-muted">Bundled with desktop</p>
              <CliCopy />
              <p className="mt-auto pt-3 text-[11px]/[1.45] text-muted max-tablet:text-[12.5px]">{CLI_NOTE}</p>
            </Panel>
          </div>
        </section>
      </Container>
    </SiteShell>
  );
}
