import type { CSSProperties } from 'react';
import Link from 'next/link';
import type { Role } from '@/lib/fig';
import { FOOTER_COLS, FOOTER_LINE, NAV_LINKS, EARLY_ACCESS_URL, type FooterLink as FooterEntry } from '@/lib/site';
import { AppScreen } from './AppScreen';
import { DotGlow } from './DotGlow';
import { HashAnchors } from './HashAnchors';
import { MobileMenu } from './MobileMenu';
import { SiteButton } from './SiteButton';
import { SiteFooter } from './SiteFooter';
import { SiteHeader } from './SiteHeader';
import {
  Art,
  Button,
  Cap,
  Card,
  Dotted,
  Glyph,
  Logo,
  Mark,
  Pill,
  ProviderIcon,
  Tile,
  Txt,
  u,
} from './Tone';

/** Place in a row: the scroll animation starts a little later for each one. */
const nth = (i: number) => ({ '--i': i }) as CSSProperties;

type Job = { role: Role; icon: string; title: string; frac: number | null };

const JOBS: Job[] = [
  { role: 'teal', icon: 'rotate-ccw', title: 'Restoring Photos', frac: 0.42 },
  { role: 'device', icon: 'hard-drive-upload', title: 'Backing up MacBook Pro', frac: 0.18 },
  { role: 'amber', icon: 'brush-cleaning', title: 'Cleanup · Work files', frac: null },
];

const HEAD = 'Back up what matters.\nKeep it yours.';
const SUB =
  'Syncter is an encrypted backup client for the storage you already trust. Recover a version on native desktop and mobile; web recovery is browser-safe.';
const SUB_M =
  'An encrypted backup client for the storage you already trust. Recover versions on desktop and mobile; web recovery is browser-safe.';
const STEPS = [
  {
    num: '01',
    title: 'Connect where it lives.',
    body: 'Choose a folder on this device or connect Google Drive, OneDrive, Dropbox, S3, Backblaze B2, Cloudflare R2, or a network folder.',
    subject: 'connect',
  },
  {
    num: '02',
    title: 'Choose what to protect.',
    body: 'Add folders, tags, include and exclude patterns. Skip unchanged versions, run a dry run, or keep one filesystem.',
    subject: 'first',
  },
  {
    num: '03',
    title: 'Recover a version.',
    body: 'Browse a version, compare versions, and recover a folder, a file, or a whole version.',
    subject: 'done',
  },
] as const;
const LANES: Array<{ role: Role; lane: string; subject: string; title: string; body: string; job: Job }> = [
  { role: 'device', lane: '→ Back up', subject: 'first', title: STEPS[0].title, body: STEPS[0].body, job: JOBS[1] },
  { role: 'teal', lane: '← Recover', subject: 'restore', title: STEPS[2].title, body: STEPS[2].body, job: JOBS[0] },
];
const PROVIDERS: Array<[string, string]> = [
  ['google-drive', 'Google Drive'],
  ['onedrive', 'OneDrive'],
  ['dropbox', 'Dropbox'],
  ['cloudflare', 'Cloudflare R2'],
  ['backblaze', 'Backblaze B2'],
  ['amazon-s3', 'S3 compatible'],
];
const SPECS: Array<[string, string]> = [
  ['Open format', 'documented, encrypted, deduplicated versions'],
  ['Native engine', 'runs on this device, not a web service'],
  ['Local-first', 'local backups work without sync'],
  ['Encrypted', 'keys stay in your encrypted vault'],
  ['No lock-in', 'your backups stay readable outside Syncter'],
  ['Any device', 'macOS, Windows, Linux, iOS, Android, web'],
];
const PLATFORMS: Array<[string, string]> = [
  ['macOS', 'native'],
  ['Windows', 'native'],
  ['Linux', 'native'],
  ['iOS', 'native'],
  ['Android', 'native'],
  ['Web', 'standalone / embedded'],
];
const BULLETS: Array<[string, string]> = [
  ['Encrypted backups', 'open format · keys in your encrypted vault'],
  ['Use your own storage', 'cloud, network folder, or local folder'],
  ['Offline first', 'local backups work without the sync service'],
  ['No lock-in', 'your backups stay readable outside Syncter'],
];
const P_BULLETS: Array<[string, string]> = [
  ['Encrypted backups', 'open format · keys in your vault'],
  ['Use your own storage', 'cloud, network folder, or local'],
  ['Offline first', 'local backups work without sync'],
];
const RESTORE_BODY =
  'Pick a version, inspect the files, choose a destination. The overwrite rule is explicit and the dry run is one switch away.';
const STEPS_SUB = 'Three steps, no new storage account, no proprietary format.';
const STORAGE_BODY =
  'Syncter is local-first. Backup execution stays on your device. The account server handles sign-in and holds locked copies of your keys and settings — it does not run backups or store your backed-up files.';
const OPEN_BODY = 'A documented backup format, a native engine, and no opaque storage layer.';
const PLATFORMS_BODY =
  'Full filesystem backup and recovery on native desktop and mobile. Web supports remote backups, browser-upload backup and browser-safe recovery.';
const P_PLATFORMS_BODY =
  'Native desktop and mobile support full filesystem backup. Web supports remote backups and browser-safe recovery.';
const P_STORAGE_BODY =
  'Backup execution stays on your device. The sync service handles sign-in and settings; it does not run backups or store your backed-up files.';
const CTA_BODY = 'Start with a folder on this device, or connect the storage you already use.';
const PROVIDERS_LINE = 'SFTP  ·  SMB  ·  WebDAV  ·  local folders';

function FooterLink({ item }: { item: FooterEntry }) {
  if (!item.href) {
    return <span className="landing-link landing-link-text">{item.label}</span>;
  }
  if (item.href.startsWith('/')) {
    return (
      <Link className="landing-link" href={item.href}>
        {item.label}
      </Link>
    );
  }
  return (
    <a className="landing-link" href={item.href} target="_blank" rel="noopener noreferrer">
      {item.label}
    </a>
  );
}

function NavLinks() {
  return (
    <>
      {NAV_LINKS.map((item, i) => (
        <Link
          key={item.label}
          href={item.href}
          className="landing-link"
          style={{
            position: 'absolute',
            left: u(560 + i * 100),
            top: u(38),
            fontSize: u(14),
            color: 'var(--tone-muted)',
          }}
        >
          {item.label}
        </Link>
      ))}
    </>
  );
}

/* ------------------------------------------------------------------ */
/* Desktop: 1440 frames                                                */
/* ------------------------------------------------------------------ */

const D = (() => {
  const gap = 140;
  let y = 900 + 780 + gap;
  const steps = y;
  y += 720 + gap;
  const providers = y;
  y += 328 + gap;
  const localFirst = y;
  y += 554 + gap;
  const open = y;
  y += 492 + gap;
  const platforms = y;
  y += 550 + gap;
  const cta = y;
  y += 312 + gap;
  const footer = y;
  y += 210;
  return { steps, providers, localFirst, open, platforms, cta, footer, height: y + 80 };
})();

function DesktopSection({
  id,
  anchor,
  top,
  height,
  children,
}: {
  id?: string;
  anchor?: string;
  top: number;
  height: number;
  children: React.ReactNode;
}) {
  return (
    <section
      id={id}
      data-anchor={anchor}
      className="tone-section"
      style={{ top: u(top), height: u(height) }}
    >
      {children}
    </section>
  );
}

function DesktopNav() {
  return (
    <>
      <Logo x={72} y={30} size={30} />
      <Txt x={112} y={34} size={20} weight={700} tracking={-0.4}>
        Syncter
      </Txt>
      <NavLinks />
      <Button label="Get early access" href={EARLY_ACCESS_URL} x={1178} y={26} w={190} h={40} />
    </>
  );
}

function LaneCard({
  cardX,
  cardY,
  w,
  h,
  artY,
  artW,
  titleY,
  bodyY,
  bodyW,
  pillY,
  pillW,
  lane,
  i,
}: {
  cardX: number;
  cardY: number;
  w: number;
  h: number;
  artY: number;
  artW: number;
  titleY: number;
  bodyY: number;
  bodyW: number;
  pillY: number;
  pillW: number;
  lane: (typeof LANES)[number];
  i: number;
}) {
  const capSize = w === 342 ? 11 : 12;
  const titleSize = w === 342 ? 18 : 24;
  const bodySize = w === 342 ? 12.5 : 14.5;
  return (
    <Card
      x={cardX}
      y={cardY}
      w={w}
      h={h}
      glow={{ role: lane.role, cx: w / 2, cy: 314 * (w / 628), R: 220 * (w / 628) }}
      style={nth(i)}
    >
      <Cap text={lane.lane} x={32 * (w / 628)} y={32 * (w / 628)} color={`var(--tone-role-${lane.role})`} size={capSize} />
      <Art subject={lane.subject} x={(w - artW) / 2} y={artY} w={artW} />
      <Txt x={32 * (w / 628)} y={titleY} size={titleSize} weight={650} tracking={-0.6}>
        {lane.title}
      </Txt>
      <Txt x={32 * (w / 628)} y={bodyY} w={bodyW} size={bodySize} color="var(--tone-muted)" line={1.55}>
        {lane.body}
      </Txt>
      <Pill x={32 * (w / 628)} y={pillY} w={pillW} job={lane.job} />
    </Card>
  );
}

function DesktopLocalFirstDiagram() {
  return (
    <Card x={760} y={100} w={608} h={408}>
      <Txt x={40} y={40} size={13} weight={600}>
        This device
      </Txt>
      <Tile role="device" icon="laptop" x={40} y={66} size={56} />
      <Txt x={40} y={134} size={10} color="var(--tone-muted)" mono>
        backup engine
      </Txt>
      <Txt x={368} y={40} w={200} size={13} weight={600} align="right">
        Your storage
      </Txt>
      <Tile role="cloud" icon="cloud" x={512} y={66} size={56} />
      <Txt x={328} y={134} w={240} size={10} color="var(--tone-muted)" align="right" mono>
        encrypted backup
      </Txt>
      <Dotted x1={104} y1={94} x2={504} y2={94} />
      <svg style={{ position: 'absolute', left: u(504), top: u(90) }} width={u(8)} height={u(8)} viewBox="0 0 8 8">
        <path d="M0 0 L8 4 L0 8 Z" fill="var(--tone-muted)" />
      </svg>
      <svg style={{ position: 'absolute', left: u(96), top: u(90) }} width={u(8)} height={u(8)} viewBox="0 0 8 8">
        <path d="M8 0 L0 4 L8 8 Z" fill="var(--tone-muted)" />
      </svg>
      <svg
        style={{ position: 'absolute', left: u(303.5), top: u(150) }}
        width={u(1)}
        height={u(100)}
        viewBox="0 0 1 100"
      >
        <line x1="0.5" y1="0" x2="0.5" y2="100" stroke="var(--tone-faint)" strokeWidth={1} strokeDasharray="4 4" />
      </svg>
      <Txt x={316} y={186} size={9} color="var(--tone-faint)" mono>
        optional
      </Txt>
      <div
        style={{
          position: 'absolute',
          left: u(194),
          top: u(250),
          width: u(220),
          height: u(90),
          borderRadius: u(10),
          background: 'var(--tone-canvas)',
          boxShadow: `inset 0 0 0 ${u(1)} var(--tone-line)`,
        }}
      />
      <Txt x={214} y={268} size={12} weight={600}>
        Syncter sync service
      </Txt>
      <Txt x={214} y={290} w={190} size={9} color="var(--tone-muted)">
        accounts · settings · backup details
      </Txt>
      <Txt x={40} y={372} w={320} size={11} color="var(--tone-muted)">
        Backups never travel through the sync service.
      </Txt>
    </Card>
  );
}

function DesktopLanding() {
  return (
    <div className="landing-desktop-wrap">
      <div className="landing-desktop-outer">
        <div className="tone-frame landing-desktop-frame">
          {/* Hero */}
          <DesktopSection id="d-top" anchor="top" top={0} height={900}>
            <header className="tone-group">
              <DesktopNav />
            </header>
            <div style={{ position: 'absolute', left: u(740), top: u(6), width: u(750) }}>
              <HeroStage />
            </div>
            <Cap text="Private backup · your storage" x={72} y={210} color="var(--tone-muted)" size={11} />
            <Txt x={70} y={244} size={72} weight={650} tracking={-3.6} line={0.98}>
              {HEAD}
            </Txt>
            <Txt x={72} y={430} w={440} size={17} color="var(--tone-muted)" line={1.55}>
              {SUB}
            </Txt>
            <Button label="Get early access" href={EARLY_ACCESS_URL} x={72} y={540} w={220} h={54} />
            <Button label="See how it works" href="#how-it-works" x={308} y={540} w={210} h={54} kind="secondary" />
            <Txt x={72} y={618} size={12.5} color="var(--tone-faint)">
              Local backups need no account.
            </Txt>
            {PROVIDERS.slice(0, 5).map(([key], i) => (
              <ProviderIcon key={key} provider={key} x={72 + i * 44} y={790} size={22} />
            ))}
            <Cap text="Works with the storage you already use" x={72} y={760} color="var(--tone-faint)" size={9.5} />
          </DesktopSection>

          {/* Signature section */}
          <DesktopSection id="d-restore" anchor="restore" top={900} height={780}>
            <Txt x={72} y={80} w={900} size={44} weight={650} tracking={-1.8}>
              A backup is only as good as its restore.
            </Txt>
            <Txt x={72} y={146} w={640} size={16} color="var(--tone-muted)" line={1.55}>
              {RESTORE_BODY}
            </Txt>
            {LANES.map((lane, i) => (
              <LaneCard
                key={lane.lane}
                cardX={72 + i * 668}
                cardY={240}
                w={628}
                h={470}
                artY={60}
                artW={300}
                titleY={300}
                bodyY={340}
                bodyW={560}
                pillY={396}
                pillW={564}
                lane={lane}
                i={i}
              />
            ))}
            <Mark variant="hinge" x={668} y={420} size={104} />
          </DesktopSection>

          {/* 01 How it works */}
          <DesktopSection id="d-how-it-works" anchor="how-it-works" top={D.steps} height={720}>
            <Cap text="How it works" x={72} y={0} color="var(--tone-muted)" size={11} />
            <Txt x={72} y={30} size={44} weight={650} tracking={-1.8}>
              A backup you can actually recover.
            </Txt>
            <Txt x={72} y={96} size={16} color="var(--tone-muted)">
              {STEPS_SUB}
            </Txt>
            {STEPS.map((step, i) => {
              const roles: Role[] = ['cloud', 'device', 'green'];
              return (
                <Card key={step.num} x={72 + i * 440} y={160} w={416} h={560} glow={{ role: roles[i], cx: 208, cy: 248, R: 190 }} style={nth(i)}>
                  <Txt x={32} y={26} size={64} weight={800} color={`var(--tone-role-${roles[i]})`} tracking={-3}>
                    {step.num}
                  </Txt>
                  <Art subject={step.subject} x={32} y={116} w={352} />
                  <Txt x={32} y={404} size={24} weight={650} tracking={-0.6}>
                    {step.title}
                  </Txt>
                  <Txt x={32} y={444} w={352} size={14.5} color="var(--tone-muted)" line={1.55}>
                    {step.body}
                  </Txt>
                </Card>
              );
            })}
          </DesktopSection>

          {/* Storage providers */}
          <DesktopSection id="d-storage" anchor="storage" top={D.providers} height={328}>
            <Txt x={72} y={0} size={44} weight={650} tracking={-1.8}>
              Works with the storage you already use
            </Txt>
            {PROVIDERS.map(([key, name], i) => {
              const cell = 1296 / 6;
              const cx = 72 + i * cell;
              return (
                <div key={key} className="tone-item" style={nth(i)}>
                  <Tile provider={key} x={cx} y={96} size={56} />
                  <Txt x={cx} y={96 + 72} w={cell - 20} size={13.5} weight={600}>
                    {name}
                  </Txt>
                </div>
              );
            })}
            <div className="lane-track" style={{ position: 'absolute', left: u(72), top: u(96 + 136 - 32), width: u(1296), height: u(64) }}>
              <Mark variant="lane" x={0} y={4} size={56} />
              <Dotted x1={76} y1={32} x2={1296} y2={32} />
            </div>
            <Txt x={72} y={96 + 136 + 56} size={13} color="var(--tone-faint)">
              {PROVIDERS_LINE}
            </Txt>
          </DesktopSection>

          {/* Your storage, your rules */}
          <DesktopSection top={D.localFirst} height={554}>
            <Cap text="Your storage, your rules" x={72} y={0} color="var(--tone-muted)" size={11} />
            <Txt x={72} y={30} size={52} weight={650} tracking={-2.2}>
              Your storage. Your rules.
            </Txt>
            <Txt x={72} y={120} w={560} size={15.5} color="var(--tone-muted)" line={1.6}>
              {STORAGE_BODY}
            </Txt>
            {BULLETS.map(([title, body], i) => {
              const yy = 250 + i * 68;
              return (
                <div key={title} className="tone-item">
                  <div
                    style={{
                      position: 'absolute',
                      left: u(72 + 4),
                      top: u(yy + 6),
                      width: u(6),
                      height: u(6),
                      borderRadius: u(3),
                      background: 'var(--tone-primary)',
                    }}
                  />
                  <Txt x={96} y={yy} size={14} weight={600}>
                    {title}
                  </Txt>
                  <Txt x={96} y={yy + 22} size={11.5} color="var(--tone-muted)">
                    {body}
                  </Txt>
                </div>
              );
            })}
            <DesktopLocalFirstDiagram />
          </DesktopSection>

          {/* Open by design */}
          <DesktopSection id="d-security" anchor="security" top={D.open} height={492}>
            <Cap text="Open by design" x={72} y={0} color="var(--tone-muted)" size={11} />
            <Txt x={72} y={30} size={44} weight={650} tracking={-1.8}>
              Open where it matters.
            </Txt>
            <Txt x={72} y={96} size={16} color="var(--tone-muted)">
              {OPEN_BODY}
            </Txt>
            {SPECS.map(([head, body], i) => {
              const xx = 72 + (i % 2) * 360;
              const yy = 160 + Math.floor(i / 2) * 100;
              return (
                <div key={head} className="tone-item" style={nth(i % 2)}>
                  <Txt x={xx} y={yy} size={12} color="var(--tone-ink)" tracking={1} mono>
                    {head}
                  </Txt>
                  <Txt x={xx} y={yy + 26} w={330} size={12.5} color="var(--tone-muted)" line={1.55}>
                    {body}
                  </Txt>
                </div>
              );
            })}
            <Art subject="protected" x={928} y={150} w={440} />
          </DesktopSection>

          {/* Platforms */}
          <DesktopSection top={D.platforms} height={550}>
            <Cap text="One product, honest runtimes" x={72} y={0} color="var(--tone-muted)" size={11} />
            <Txt x={72} y={30} size={44} weight={650} tracking={-1.8} line={1.08}>
              {'Native where it should be.\nWeb where it can be.'}
            </Txt>
            <Txt x={72} y={150} w={760} size={16} color="var(--tone-muted)" line={1.6}>
              {PLATFORMS_BODY}
            </Txt>
            {PLATFORMS.map(([name, kind], i) => (
              <Card key={name} x={72 + (i % 3) * 440} y={270 + Math.floor(i / 3) * 136} w={416} h={112} style={nth(i % 3)}>
                <Txt x={24} y={30} size={22} weight={650} tracking={-0.4}>
                  {name}
                </Txt>
                <Txt x={24} y={66} size={10} color="var(--tone-muted)" tracking={1} mono>
                  {kind}
                </Txt>
              </Card>
            ))}
          </DesktopSection>

          {/* CTA */}
          <DesktopSection id="d-early-access" anchor="early-access" top={D.cta} height={372}>
            <Card x={72} y={0} w={1296} h={312}>
              <Mark variant="cta" x={830} y={-70} size={560} opacity={0.16} />
              <Txt x={40} y={56} size={40} weight={600} tracking={-1.6}>
                Set up your first backup.
              </Txt>
              <Txt x={40} y={116} w={640} size={15} color="var(--tone-muted)" line={1.55}>
                {CTA_BODY}
              </Txt>
              <Button label="Get early access" href={EARLY_ACCESS_URL} x={40} y={186} w={220} h={52} />
              <Txt x={40} y={258} size={11} color="var(--tone-faint)">
                No pricing announced.
              </Txt>
            </Card>
          </DesktopSection>

          {/* Footer */}
          <DesktopSection top={D.footer} height={210}>
            <footer className="tone-group">
              <div style={{ position: 'absolute', left: u(72), top: 0, width: u(1296), height: u(1), background: 'var(--tone-line)' }} />
              <Logo x={72} y={34} size={26} />
              <Txt x={116} y={38} size={20} weight={700} tracking={-0.4}>
                Syncter
              </Txt>
              {FOOTER_COLS.map(({ head, items }, i) => {
                const xx = 760 + i * 150;
                return (
                  <div key={head}>
                    <Txt x={xx} y={34} size={10} weight={600} tracking={0.8} mono>
                      {head}
                    </Txt>
                    {items.map((item, j) => (
                      <span key={item.label} style={{ position: 'absolute', left: u(xx), top: u(58 + j * 22), fontSize: u(10.5), color: 'var(--tone-muted)' }}>
                        <FooterLink item={item} />
                      </span>
                    ))}
                  </div>
                );
              })}
              <Txt x={72} y={170} w={900} size={9.5} color="var(--tone-faint)">
                {FOOTER_LINE}
              </Txt>
            </footer>
          </DesktopSection>
        </div>
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Mobile: 390 frame                                                   */
/* ------------------------------------------------------------------ */

const M = (() => {
  const gap = 112;
  let y = 844 + gap;
  const restore = y;
  y += 1000 + gap;
  const steps = y;
  y += 1021 + gap;
  const providers = y;
  y += 368 + gap;
  const localFirst = y;
  y += 758 + gap;
  const open = y;
  y += 662 + gap;
  const platforms = y;
  y += 468 + gap;
  const cta = y;
  y += 372 + gap;
  const footer = y;
  y += 400;
  return { restore, steps, providers, localFirst, open, platforms, cta, footer, height: y + 64 };
})();

function MobileNav() {
  return (
    <>
      <Logo x={24} y={24} size={26} />
      <Txt x={58} y={27} size={18} weight={700} tracking={-0.4}>
        Syncter
      </Txt>
      <MobileMenu />
    </>
  );
}

function MobileLocalFirstDiagram() {
  return (
    <Card x={24} y={366} w={342} h={360}>
      <Txt x={24} y={28} size={12} weight={600}>
        This device
      </Txt>
      <Tile role="device" icon="laptop" x={24} y={52} size={44} />
      <Txt x={24} y={108} size={8.5} color="var(--tone-muted)" mono>
        backup engine
      </Txt>
      <Txt x={168} y={28} w={150} size={12} weight={600} align="right">
        Your storage
      </Txt>
      <Tile role="cloud" icon="cloud" x={274} y={52} size={44} />
      <Txt x={128} y={108} w={190} size={8.5} color="var(--tone-muted)" align="right" mono>
        encrypted backup
      </Txt>
      <Dotted x1={80} y1={74} x2={266} y2={74} />
      <svg style={{ position: 'absolute', left: u(266), top: u(70) }} width={u(8)} height={u(8)} viewBox="0 0 8 8">
        <path d="M0 0 L8 4 L0 8 Z" fill="var(--tone-muted)" />
      </svg>
      <svg style={{ position: 'absolute', left: u(68), top: u(70) }} width={u(8)} height={u(8)} viewBox="0 0 8 8">
        <path d="M8 0 L0 4 L8 8 Z" fill="var(--tone-muted)" />
      </svg>
      <svg
        style={{ position: 'absolute', left: u(170.5), top: u(130) }}
        width={u(1)}
        height={u(86)}
        viewBox="0 0 1 86"
      >
        <line x1="0.5" y1="0" x2="0.5" y2="86" stroke="var(--tone-faint)" strokeWidth={1} strokeDasharray="4 4" />
      </svg>
      <Txt x={183} y={160} size={8.5} color="var(--tone-faint)" mono>
        optional
      </Txt>
      <div
        style={{
          position: 'absolute',
          left: u(61),
          top: u(216),
          width: u(220),
          height: u(86),
          borderRadius: u(10),
          background: 'var(--tone-canvas)',
          boxShadow: `inset 0 0 0 ${u(1)} var(--tone-line)`,
        }}
      />
      <Txt x={81} y={234} size={12} weight={600}>
        Syncter sync service
      </Txt>
      <Txt x={81} y={256} w={190} size={9} color="var(--tone-muted)">
        accounts · settings · backup details
      </Txt>
      <Txt x={24} y={324} w={294} size={11} color="var(--tone-muted)">
        Backups never travel through the sync service.
      </Txt>
    </Card>
  );
}

function MobileLanding() {
  return (
    <div className="landing-mobile-wrap">
      <div className="landing-mobile-outer">
        <div className="tone-frame landing-mobile-frame">
          {/* Phone hero */}
          <DesktopSection id="m-top" anchor="top" top={0} height={844}>
            <header className="tone-group">
              <MobileNav />
            </header>
            <div style={{ position: 'absolute', left: u(28), top: u(34), width: u(350) }}>
              <HeroStage />
            </div>
            <Txt x={24} y={420} size={44} weight={650} tracking={-2} line={0.98}>
              {'Back up what\nmatters.\nKeep it yours.'}
            </Txt>
            <Txt x={24} y={580} w={342} size={14.5} color="var(--tone-muted)" line={1.5}>
              {SUB_M}
            </Txt>
            <Button label="Get early access" href={EARLY_ACCESS_URL} x={24} y={690} w={342} h={52} />
            <Txt x={24} y={760} w={342} size={12} color="var(--tone-faint)" align="center">
              Local backups need no account.
            </Txt>
          </DesktopSection>

          {/* Restore */}
          <DesktopSection id="m-restore" anchor="restore" top={M.restore} height={1000}>
            <Txt x={24} y={0} w={342} size={26} weight={650} tracking={-1} line={1.12}>
              A backup is only as good as its restore.
            </Txt>
            <Txt x={24} y={74} w={342} size={12.5} color="var(--tone-muted)" line={1.55}>
              {RESTORE_BODY}
            </Txt>
            {LANES.map((lane, i) => (
              <Card
                key={lane.lane}
                x={24}
                y={160 + i * 432}
                w={342}
                h={408}
                glow={{ role: lane.role, cx: 171, cy: 124, R: 170 }}
              >
                <Cap text={lane.lane} x={24} y={24} color={`var(--tone-role-${lane.role})`} size={11} />
                <Art subject={lane.subject} x={81} y={56} w={180} />
                <Txt x={24} y={214} size={18} weight={650} tracking={-0.4}>
                  {lane.title}
                </Txt>
                <Txt x={24} y={246} w={294} size={12.5} color="var(--tone-muted)" line={1.55}>
                  {lane.body}
                </Txt>
                <Pill x={24} y={320} w={294} job={lane.job} />
              </Card>
            ))}
          </DesktopSection>

          {/* Steps */}
          <DesktopSection id="m-how-it-works" anchor="how-it-works" top={M.steps} height={1021}>
            <Cap text="How it works" x={24} y={0} color="var(--tone-muted)" size={10.5} />
            <Txt x={24} y={26} w={342} size={26} weight={650} tracking={-1} line={1.12}>
              A backup you can actually recover.
            </Txt>
            <Txt x={24} y={96} w={342} size={12.5} color="var(--tone-muted)" line={1.55}>
              {STEPS_SUB}
            </Txt>
            {STEPS.map((step, i) => {
              const roles: Role[] = ['cloud', 'device', 'green'];
              return (
                <Card key={step.num} x={24} y={165 + i * 292} w={342} h={272}>
                  <Txt x={24} y={22} size={48} weight={800} color={`var(--tone-role-${roles[i]})`} tracking={-2}>
                    {step.num}
                  </Txt>
                  <Art subject={step.subject} x={188} y={22} w={130} />
                  <Txt x={24} y={142} size={17} weight={650} tracking={-0.4}>
                    {step.title}
                  </Txt>
                  <Txt x={24} y={172} w={294} size={12} color="var(--tone-muted)" line={1.55}>
                    {step.body}
                  </Txt>
                </Card>
              );
            })}
          </DesktopSection>

          {/* Providers */}
          <DesktopSection id="m-storage" anchor="storage" top={M.providers} height={368}>
            <Txt x={24} y={0} w={342} size={26} weight={650} tracking={-1} line={1.12}>
              Works with the storage you already use
            </Txt>
            {PROVIDERS.map(([key, name], i) => {
              const xx = 24 + (i % 3) * 114;
              const yy = 80 + Math.floor(i / 3) * 76;
              return (
                <div key={key} className="tone-item" style={nth(i % 3)}>
                  <Tile provider={key} x={xx} y={yy} size={40} />
                  <Txt x={xx} y={yy + 50} w={110} size={10}>
                    {name}
                  </Txt>
                </div>
              );
            })}
            <div className="lane-track" style={{ position: 'absolute', left: u(24), top: u(256), width: u(342), height: u(56) }}>
              <Mark variant="lane-phone" x={0} y={8} size={40} />
              <Dotted x1={56} y1={28} x2={342} y2={28} />
            </div>
            <Txt x={24} y={256 + 74} size={11} color="var(--tone-faint)">
              {PROVIDERS_LINE}
            </Txt>
          </DesktopSection>

          {/* Local first */}
          <DesktopSection top={M.localFirst} height={758}>
            <Cap text="Your storage, your rules" x={24} y={0} color="var(--tone-muted)" size={10.5} />
            <Txt x={24} y={26} w={342} size={26} weight={650} tracking={-1} line={1.08}>
              {'Your storage.\nYour rules.'}
            </Txt>
            <Txt x={24} y={96} w={342} size={12.5} color="var(--tone-muted)" line={1.55}>
              {P_STORAGE_BODY}
            </Txt>
            {P_BULLETS.map(([title, body], i) => {
              const yy = 190 + i * 52;
              return (
                <div key={title} className="tone-item">
                  <div
                    style={{
                      position: 'absolute',
                      left: u(28),
                      top: u(yy + 5),
                      width: u(5),
                      height: u(5),
                      borderRadius: u(2.5),
                      background: 'var(--tone-primary)',
                    }}
                  />
                  <Txt x={44} y={yy} size={12.5} weight={600}>
                    {title}
                  </Txt>
                  <Txt x={44} y={yy + 19} size={10} color="var(--tone-muted)">
                    {body}
                  </Txt>
                </div>
              );
            })}
            <MobileLocalFirstDiagram />
          </DesktopSection>

          {/* Open */}
          <DesktopSection top={M.open} height={662}>
            <Cap text="Open by design" x={24} y={0} color="var(--tone-muted)" size={10.5} />
            <Txt x={24} y={26} w={342} size={26} weight={650} tracking={-1}>
              Open where it matters.
            </Txt>
            <Txt x={24} y={72} w={342} size={12.5} color="var(--tone-muted)" line={1.55}>
              {OPEN_BODY}
            </Txt>
            <Art subject="protected" x={75} y={140} w={240} />
            {SPECS.map(([head, body], i) => {
              const yy = 350 + i * 52;
              return (
                <div key={head} className="tone-item">
                  <Txt x={24} y={yy} size={11} tracking={1} mono>
                    {head}
                  </Txt>
                  <Txt x={24} y={yy + 18} w={342} size={11} color="var(--tone-muted)">
                    {body}
                  </Txt>
                </div>
              );
            })}
          </DesktopSection>

          {/* Platforms */}
          <DesktopSection top={M.platforms} height={468}>
            <Cap text="One product, honest runtimes" x={24} y={0} color="var(--tone-muted)" size={10.5} />
            <Txt x={24} y={26} w={342} size={26} weight={650} tracking={-1} line={1.08}>
              {'Native where it should be.\nWeb where it can be.'}
            </Txt>
            <Txt x={24} y={96} w={342} size={12.5} color="var(--tone-muted)" line={1.55}>
              {P_PLATFORMS_BODY}
            </Txt>
            {PLATFORMS.map(([name, kind], i) => (
              <Card key={name} x={24 + (i % 2) * 179} y={196 + Math.floor(i / 2) * 96} w={163} h={80} style={nth(i % 2)}>
                <Txt x={16} y={18} size={15} weight={650} tracking={-0.3}>
                  {name}
                </Txt>
                <Txt x={16} y={46} size={8.5} color="var(--tone-muted)" tracking={0.8} mono>
                  {kind}
                </Txt>
              </Card>
            ))}
          </DesktopSection>

          {/* CTA */}
          <DesktopSection id="m-early-access" anchor="early-access" top={M.cta} height={372}>
            <Card x={24} y={0} w={342} h={372}>
              <Mark variant="cta" x={140} y={-50} size={300} opacity={0.16} />
              <Txt x={28} y={36} w={286} size={28} weight={600} tracking={-1.1} line={1.12}>
                Set up your first backup.
              </Txt>
              <Txt x={28} y={116} w={286} size={12} color="var(--tone-muted)" line={1.55}>
                {CTA_BODY}
              </Txt>
              <Button label="Get early access" href={EARLY_ACCESS_URL} x={28} y={196} w={286} h={50} />
              <Txt x={28} y={262} size={10.5} color="var(--tone-faint)">
                No pricing announced.
              </Txt>
            </Card>
          </DesktopSection>

          {/* Footer */}
          <DesktopSection top={M.footer} height={400}>
            <footer className="tone-group">
              <div style={{ position: 'absolute', left: u(24), top: 0, width: u(342), height: u(1), background: 'var(--tone-line)' }} />
              <Logo x={24} y={28} size={24} />
              <Txt x={64} y={31} size={17} weight={700} tracking={-0.4}>
                Syncter
              </Txt>
              {FOOTER_COLS.map(({ head, items }, i) => {
                const xx = 24 + (i % 2) * 174;
                const yy = 84 + Math.floor(i / 2) * 124;
                return (
                  <div key={head}>
                    <Txt x={xx} y={yy} size={10} weight={600} tracking={0.8} mono>
                      {head}
                    </Txt>
                    {items.map((item, j) => (
                      <span key={item.label} style={{ position: 'absolute', left: u(xx), top: u(yy + 22 + j * 20), fontSize: u(10.5), color: 'var(--tone-muted)' }}>
                        <FooterLink item={item} />
                      </span>
                    ))}
                  </div>
                );
              })}
              <Txt x={24} y={348} w={342} size={9} color="var(--tone-faint)" line={1.45}>
                {FOOTER_LINE}
              </Txt>
            </footer>
          </DesktopSection>
        </div>
      </div>
    </div>
  );
}


/* ------------------------------------------------------------------ */
/* Responsive flow layout: 320-1439 px (and non-390 small widths)      */
/* Text stays readable; the layout reflows.                           */
/* ------------------------------------------------------------------ */

function FlowArt({ subject, className = '' }: { subject: string; className?: string }) {
  return (
    <span className={`rl-art${className ? ` ${className}` : ''}`}>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-light.svg`} alt="" aria-hidden className="art-light" loading="lazy" />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-dark.svg`} alt="" aria-hidden className="art-dark" loading="lazy" />
    </span>
  );
}

function FlowMark({ variant, className = '' }: { variant: string; className?: string }) {
  return (
    <span className={`rl-mark${className ? ` ${className}` : ''}`} aria-hidden>
      {/* Backgrounds for the same reason as in AppScreen. */}
      <span className="art-light" style={{ backgroundImage: `url(/art/mark-${variant}-light.svg)` }} />
      <span className="art-dark" style={{ backgroundImage: `url(/art/mark-${variant}-dark.svg)` }} />
    </span>
  );
}

/** The logo with the app in front of it, on a computer and on a phone. */
function HeroStage() {
  return (
    <div className="hero-stage" role="img" aria-label="Syncter on a computer and on a phone">
      <div className="hero-view">
        <div className="hero-plane">
          <FlowMark variant="hero" className="hero-mark" />
          <AppScreen device="desktop" name="backup" />
          <AppScreen device="phone" name="running" />
        </div>
      </div>
    </div>
  );
}

function FlowPill({ job, className = '' }: { job: Job; className?: string }) {
  const pct = job.frac != null ? ` · ${Math.round(job.frac * 100)}%` : '';
  return (
    <div className={`rl-pill ${className}`}>
      <span className={`rl-pill-tile rl-role-${job.role}`} aria-hidden>
        <Glyph name={job.icon} size={18} unit={false} />
      </span>
      <span className="rl-pill-copy">
        <span className="rl-pill-title">
          {job.title}
          {pct}
        </span>
        {job.frac != null ? (
          <span className="rl-pill-track" aria-hidden>
            <span
              className={`rl-pill-fill rl-fill-${job.role}`}
              style={{ width: `${Math.round(job.frac * 100)}%` }}
            />
          </span>
        ) : null}
      </span>
    </div>
  );
}

function FlowTile({ icon, role, size = 'md' }: { icon: string; role: Role; size?: 'sm' | 'md' }) {
  return (
    <span className={`rl-tile rl-tile-${role} rl-tile-${size}`} aria-hidden>
      <Glyph name={icon} size={size === 'sm' ? 18 : 22} unit={false} />
    </span>
  );
}

function ResponsiveLanding() {
  return (
    <div className="rl">
      <section className="rl-hero" id="r-top" data-anchor="top" aria-labelledby="rl-heading">
        <div className="rl-wrap rl-hero-grid">
          <div className="rl-hero-copy">
            <p className="site-kicker rl-kicker">Private backup · your storage</p>
            <h2 id="rl-heading" className="rl-title">
              Back up what matters.
              <br />
              Keep it yours.
            </h2>
            <p className="rl-lede">{SUB}</p>
            <div className="rl-actions">
              <SiteButton label="Get early access" size="md" />
              <a className="site-btn site-btn-secondary site-btn-md" href="#how-it-works">
                <span className="site-btn-label">SEE HOW IT WORKS</span>
              </a>
            </div>
            <p className="rl-note">Local backups need no account.</p>
          </div>
          <div className="rl-hero-art">
            <HeroStage />
          </div>
        </div>
        <div className="rl-wrap rl-provider-strip">
          <p className="site-kicker rl-kicker-muted">Works with the storage you already use</p>
          <div className="rl-provider-row">
            {PROVIDERS.slice(0, 5).map(([key, name]) => (
              <span className="rl-provider" key={key} title={name}>
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={`/icons/providers/${key}.svg`} alt={name} width={22} height={22} />
              </span>
            ))}
          </div>
        </div>
      </section>

      <section className="rl-section" id="r-restore" data-anchor="restore" aria-labelledby="rl-restore-title">
        <div className="rl-wrap">
          <h2 id="rl-restore-title" className="rl-h2">
            A backup is only as good as its restore.
          </h2>
          <p className="rl-lede rl-section-lede">{RESTORE_BODY}</p>
          <div className="rl-lanes">
            {LANES.map((lane) => (
              <article key={lane.lane} className="rl-card rl-lane">
                <DotGlow role={lane.role} width={628} height={470} cx={314} cy={170} radius={220} />
                <p className={`site-kicker rl-kicker rl-text-${lane.role}`}>{lane.lane}</p>
                <FlowArt subject={lane.subject} className="rl-lane-art" />
                <h3 className="rl-card-title">{lane.title}</h3>
                <p className="rl-card-body">{lane.body}</p>
                <FlowPill job={lane.job} />
              </article>
            ))}
          </div>
        </div>
      </section>

      <section className="rl-section" id="r-how-it-works" data-anchor="how-it-works" aria-labelledby="rl-steps-title">
        <div className="rl-wrap">
          <p className="site-kicker rl-kicker-muted">How it works</p>
          <h2 id="rl-steps-title" className="rl-h2">
            A backup you can actually recover.
          </h2>
          <p className="rl-lede rl-section-lede">{STEPS_SUB}</p>
          <div className="rl-steps">
            {STEPS.map((step, i) => {
              const roles: Role[] = ['cloud', 'device', 'green'];
              return (
                <article key={step.num} className="rl-card rl-step">
                  <DotGlow role={roles[i]} width={416} height={560} cx={208} cy={248} radius={190} />
                  <p className={`rl-step-num rl-text-${roles[i]}`}>{step.num}</p>
                  <FlowArt subject={step.subject} className="rl-step-art" />
                  <h3 className="rl-card-title">{step.title}</h3>
                  <p className="rl-card-body">{step.body}</p>
                </article>
              );
            })}
          </div>
        </div>
      </section>

      <section className="rl-section" id="r-storage" data-anchor="storage" aria-labelledby="rl-storage-title">
        <div className="rl-wrap">
          <h2 id="rl-storage-title" className="rl-h2">
            Works with the storage you already use
          </h2>
          <div className="rl-storage-grid">
            {PROVIDERS.map(([key, name]) => (
              <div className="rl-storage-item" key={key}>
                <span className="rl-provider-tile">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={`/icons/providers/${key}.svg`} alt="" aria-hidden width={26} height={26} />
                </span>
                <span className="rl-storage-name">{name}</span>
              </div>
            ))}
          </div>
          <div className="rl-provider-lane">
            <FlowMark variant="lane" className="rl-mark-lane" />
            <span className="rl-dotted-line" aria-hidden />
          </div>
          <p className="rl-faint">{PROVIDERS_LINE}</p>
        </div>
      </section>

      <section className="rl-section" aria-labelledby="rl-local-title">
        <div className="rl-wrap rl-local-grid">
          <div>
            <p className="site-kicker rl-kicker-muted">Your storage, your rules</p>
            <h2 id="rl-local-title" className="rl-h2">
              Your storage. Your rules.
            </h2>
            <p className="rl-lede rl-section-lede">{STORAGE_BODY}</p>
            <ul className="rl-bullets">
              {BULLETS.map(([title, body]) => (
                <li key={title}>
                  <span className="rl-bullet-dot" aria-hidden />
                  <span className="rl-bullet-title">{title}</span>
                  <span className="rl-bullet-body">{body}</span>
                </li>
              ))}
            </ul>
          </div>
          <div className="rl-card rl-diagram">
            <p className="rl-diagram-title">This device</p>
            <div className="rl-diagram-row">
              <FlowTile icon="laptop" role="device" />
              <span className="rl-diagram-mono">backup engine</span>
            </div>
            <div className="rl-diagram-arrow" aria-hidden>
              <span className="rl-dotted-line" />
              <span className="rl-diagram-label">encrypted backup</span>
            </div>
            <div className="rl-diagram-row rl-diagram-right">
              <FlowTile icon="cloud" role="cloud" />
              <span className="rl-diagram-mono">your storage</span>
            </div>
            <div className="rl-sync-box">
              <p className="rl-sync-title">Syncter sync service</p>
              <p className="rl-sync-body">accounts · settings · backup details</p>
              <p className="rl-sync-optional">optional</p>
            </div>
            <p className="rl-sync-note">Backups never travel through the sync service.</p>
          </div>
        </div>
      </section>

      <section className="rl-section" aria-labelledby="rl-open-title">
        <div className="rl-wrap">
          <p className="site-kicker rl-kicker-muted">Open by design</p>
          <h2 id="rl-open-title" className="rl-h2">
            Open where it matters.
          </h2>
          <p className="rl-lede rl-section-lede">{OPEN_BODY}</p>
          <div className="rl-open-grid">
            <dl className="rl-specs">
              {SPECS.map(([head, body]) => (
                <div key={head}>
                  <dt>{head}</dt>
                  <dd>{body}</dd>
                </div>
              ))}
            </dl>
            <FlowArt subject="protected" className="rl-open-art" />
          </div>
        </div>
      </section>

      <section className="rl-section" aria-labelledby="rl-platforms-title">
        <div className="rl-wrap">
          <p className="site-kicker rl-kicker-muted">One product, honest runtimes</p>
          <h2 id="rl-platforms-title" className="rl-h2">
            Native where it should be. Web where it can be.
          </h2>
          <p className="rl-lede rl-section-lede">{PLATFORMS_BODY}</p>
          <div className="rl-platforms">
            {PLATFORMS.map(([name, kind]) => (
              <div className="rl-card rl-platform" key={name}>
                <p className="rl-platform-name">{name}</p>
                <p className="rl-platform-kind">{kind}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      <section className="rl-section" id="r-early-access" data-anchor="early-access" aria-labelledby="rl-cta-title">
        <div className="rl-wrap">
          <div className="rl-card rl-cta">
            <FlowMark variant="cta" className="rl-cta-mark" />
            <div className="rl-cta-copy">
              <h2 id="rl-cta-title" className="rl-cta-title">
                Set up your first backup.
              </h2>
              <p className="rl-lede rl-section-lede">{CTA_BODY}</p>
              <SiteButton label="Get early access" size="lg" />
              <p className="rl-faint rl-cta-note">No pricing announced.</p>
            </div>
          </div>
        </div>
      </section>
    </div>
  );
}

export default function Landing() {
  return (
    <main id="landing-main" className="landing-main">
      <HashAnchors />
      <h1 className="sr-only">Back up what matters. Keep it yours.</h1>
      <DesktopLanding />
      <MobileLanding />
      <div className="landing-responsive-wrap">
        <SiteHeader />
        <div className="landing-responsive">
          <ResponsiveLanding />
        </div>
        <SiteFooter />
      </div>
    </main>
  );
}
