import { Children, Fragment, type CSSProperties, type ReactNode } from 'react';
import { ChevronUp, Cloud, HardDriveUpload, Laptop, RotateCcw, type LucideIcon } from 'lucide-react';
import { PROGRESS_END, progressDots, type Role } from '@/lib/fig';
import { ROLE_TEXT, ROLE_TILE } from '@/lib/roles';
import { AppScreen } from './AppScreen';
import { LightDots } from './ButtonArt';
import { DotGlow } from './DotGlow';
import { Motion } from './Motion';
import { SiteArt } from './SiteArt';
import { SiteButton } from './SiteButton';
import { SiteFooter } from './SiteFooter';
import { SiteHeader } from './SiteHeader';
import { ThemeImage } from './ThemeImage';

/*
 * One page for every width. The plain classes are the phone design (390 px),
 * `board:` is the computer design (1440 px), and `tablet:` and `laptop:` are
 * the widths between them. `data-scene`, `data-reveal`, `pin`, `rise` and `part`
 * are for the motion: see landing-motion.css.
 */

const PROVIDERS = [
  ['google-drive', 'Google Drive'],
  ['onedrive', 'OneDrive'],
  ['dropbox', 'Dropbox'],
  ['cloudflare', 'Cloudflare R2'],
  ['backblaze', 'Backblaze B2'],
  ['amazon-s3', 'S3 compatible'],
];

const WRAP = 'mx-auto w-full max-w-300 px-6 tablet:px-10 board:max-w-360 board:px-18';
/** The space between a kicker and its title, and between a title and its text. */
const TITLE_GAP = 'mt-4 tablet:mt-3 board:mt-7';
const TEXT_GAP = 'mt-3 tablet:mt-4.5 board:mt-2.5';

/** Place in a row: the entrance starts a little later for each one. */
const nth = (i: number) => ({ '--i': i }) as CSSProperties;

/** With `room`, the section stays on a computer's screen for that much more scroll, while its scene plays. */
function Section({ id, className = '', room, children }: { id?: string; className?: string; room?: string; children: ReactNode }) {
  return (
    <section
      id={id}
      data-scene={room && 'pinned'}
      style={{ '--room': room } as CSSProperties}
      className={`mt-28 scroll-mt-[10vh] tablet:mt-14 board:mt-35 ${room ? 'pinned' : ''}`}
    >
      <div className={`pin ${WRAP} ${className}`}>{children}</div>
    </section>
  );
}

/** A heading in words, so each one can rise on its own. */
function Words({ children }: { children: ReactNode }) {
  return Children.toArray(children)
    .flatMap((part) => (typeof part === 'string' ? part.trim().split(/\s+/) : [part]))
    .map((word, i) =>
      typeof word === 'string' ? (
        <Fragment key={i}>
          <span className="word">
            <span style={nth(i)}>{word}</span>
          </span>{' '}
        </Fragment>
      ) : (
        word
      ),
    );
}

function Kicker({ children }: { children: ReactNode }) {
  return (
    <p data-reveal="text" className="caps text-[10.5px] text-muted tablet:text-[11px]">
      {children}
    </p>
  );
}

function H2({ className, large = false, children }: { className: string; large?: boolean; children: ReactNode }) {
  return (
    <h2
      data-reveal="words"
      className={`text-[26px]/[1.12] font-[650] tracking-[-1px] tablet:text-[38px]/[1.08] tablet:tracking-[-1.6px] ${
        large ? 'board:text-[52px] board:tracking-[-2.2px]' : 'board:text-[44px] board:tracking-[-1.8px]'
      } ${className}`}
    >
      <Words>{children}</Words>
    </h2>
  );
}

function Text({ className, children }: { className: string; children: ReactNode }) {
  return (
    <p data-reveal="text" className={`text-[12.5px]/[1.55] text-muted tablet:text-[15px] board:text-[16px] ${className}`}>
      {children}
    </p>
  );
}

function Mark({ variant, className }: { variant: string; className: string }) {
  return <ThemeImage light={`/art/mark-${variant}-light.svg`} dark={`/art/mark-${variant}-dark.svg`} className={className} />;
}

function Tile({ icon: Icon, role, className }: { icon: LucideIcon; role: Role; className: string }) {
  return (
    <span aria-hidden className={`relative grid flex-none place-items-center overflow-hidden text-white ${ROLE_TILE[role]} ${className}`}>
      <LightDots radius={10} className="opacity-50" />
      <Icon className="relative size-1/2" strokeWidth={2} />
    </span>
  );
}

/* Hero --------------------------------------------------------------- */

/** The logo with the app in front of it, on a computer and on a phone. Lengths follow the width of the picture. */
function HeroStage() {
  return (
    <div role="img" aria-label="Syncter on a computer and on a phone" className="hero-stage @container">
      <div className="hero-view h-[112cqw] perspective-[253cqw] perspective-origin-[50%_60cqw]">
        <div className="hero-plane relative h-[120cqw] transform-3d">
          <span className="hero-mark absolute -top-[20.1cqw] -left-[18.7cqw] aspect-square w-[144.5cqw]">
            <Mark variant="hero" className="size-full" />
          </span>
          <AppScreen device="desktop" name="backup" className="hero-desktop absolute top-[53.3cqw] left-[8cqw] w-[82.7cqw]" />
          <AppScreen device="phone" name="running" className="hero-phone absolute top-[54.7cqw] -left-[1.3cqw] w-[24cqw]" />
        </div>
      </div>
    </div>
  );
}

function Hero() {
  return (
    <section
      id="top"
      data-scene="pinned"
      style={{ '--room': '110vh' } as CSSProperties}
      className="hero @container -mt-18 tablet:-mt-22 wide:-mt-24"
    >
      <div className="pin relative min-h-svh overflow-clip">
        <HeroStage />
        {/* The shadow of the picture ends softly, not at the edge of this box. */}
        <div className="absolute inset-x-0 bottom-0 h-20 bg-linear-to-t from-canvas" />
        {/* Above the picture, so its shadow does not darken the text. */}
        <div
          className={`hero-copy relative z-1 flex min-h-svh flex-col pt-[calc(34px+1.12*var(--w))] pb-16.5 tablet:pb-10 laptop:justify-center laptop:pt-24 board:pt-37.5 ${WRAP}`}
        >
          <div className="laptop:w-[calc(50%-20px)] board:w-auto">
            <p className="intro caps text-[11px] text-muted max-tablet:hidden">Private backup · your storage</p>
            <h1 className="-mt-1.5 text-[44px]/[0.98] font-[650] tracking-[-2px] tablet:mt-4 tablet:text-[48px]/[1.02] tablet:tracking-[-2.2px] board:mt-[23px] board:-ml-0.5 board:text-[72px]/[0.98] board:tracking-[-3.6px]">
              <Words>
                Back up what matters.
                <br />
                Keep it yours.
              </Words>
            </h1>
            <p
              style={nth(1)}
              className="intro mt-7.5 text-[14.5px]/[1.5] text-muted tablet:mt-4.5 tablet:max-w-135 tablet:text-[16px]/[1.55] board:mt-11 board:max-w-110 board:text-[17px]"
            >
              Syncter is an encrypted backup client for the storage you already trust. Recover a version on native
              desktop and mobile; web recovery is browser-safe.
            </p>
            <div style={nth(2)} className="intro mt-6 flex flex-wrap gap-3 tablet:mt-6.5 board:mt-8 board:gap-4">
              <SiteButton size="hero" dots />
              <SiteButton size="hero" dots kind="secondary" label="See how it works" href="#how-it-works" className="max-tablet:hidden" />
            </div>
            <p
              style={nth(3)}
              className="intro mt-4.5 text-center text-[12px] text-faint tablet:mt-4 tablet:text-left tablet:text-[14px] board:mt-6 board:text-[12.5px]"
            >
              Local backups need no account.
            </p>
          </div>
          <div style={nth(4)} className="intro mt-7 max-tablet:hidden board:mt-30">
            <p className="caps text-[11px] text-muted board:text-[9.5px] board:text-faint">Works with the storage you already use</p>
            <div className="mt-3 flex board:mt-5">
              {PROVIDERS.slice(0, 5).map(([key, name]) => (
                <span key={key} className="w-11">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={`/icons/providers/${key}.svg`} alt={name} className="h-5.5 w-auto" />
                </span>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

/* Back up and Recover -------------------------------------------------- */

type LaneProps = {
  role: 'device' | 'teal';
  name: string;
  art: string;
  title: string;
  body: string;
  job: { icon: LucideIcon; title: string; percent: number };
};

const LANES: LaneProps[] = [
  {
    role: 'device',
    name: '→ Back up',
    art: 'first',
    title: 'Connect where it lives.',
    body: 'Choose a folder on this device or connect Google Drive, OneDrive, Dropbox, S3, Backblaze B2, Cloudflare R2, or a network folder.',
    job: { icon: HardDriveUpload, title: 'Backing up MacBook Pro', percent: 18 },
  },
  {
    role: 'teal',
    name: '← Recover',
    art: 'restore',
    title: 'Recover a version.',
    body: 'Browse a version, compare versions, and recover a folder, a file, or a whole version.',
    job: { icon: RotateCcw, title: 'Restoring Photos', percent: 42 },
  },
];

const END_DOTS = progressDots();
const BAR = {
  device: { solid: 'bg-device', fade: 'from-device', dots: 'fill-device' },
  teal: { solid: 'bg-teal', fade: 'from-teal', dots: 'fill-teal' },
};

/** A running job. The number and the bar both read `--pct` from the lane, so they always agree. */
function JobPill({ role, icon, title }: { role: LaneProps['role']; icon: LucideIcon; title: string }) {
  return (
    <div className="flex h-14.5 items-center gap-3 rounded-full bg-tab pr-3.5 pl-3 shadow-float inset-ring inset-ring-line backdrop-blur-[30px]">
      <Tile icon={icon} role={role} className="size-8.5 rounded-[9.5px]" />
      <div className="min-w-0 flex-1 pb-1">
        <p className="job-percent flex whitespace-nowrap text-[13px] font-semibold tablet:text-[14px]">
          <span className="truncate">{title}</span>
        </p>
        <div aria-hidden className="mt-1.5 mr-12.5 h-1 overflow-hidden rounded-full bg-track">
          <div className="job-bar flex h-full">
            <span className={`flex-1 ${BAR[role].solid}`} />
            <svg className={`h-1 w-12 flex-none bg-linear-to-r to-transparent to-55% ${BAR[role].fade} ${BAR[role].dots}`} viewBox={`0 0 ${PROGRESS_END} 4`}>
              <path d={END_DOTS} />
            </svg>
          </div>
        </div>
      </div>
      <ChevronUp aria-hidden width={18} height={18} strokeWidth={2.4} className="flex-none text-muted" />
    </div>
  );
}

function Lane({ index, role, name, art, title, body, job }: LaneProps & { index: number }) {
  return (
    <article
      style={{ '--i': index, '--pct': job.percent } as CSSProperties}
      className="lane rise panel relative isolate flex min-h-102 flex-col overflow-hidden p-6 pb-7.5 tablet:min-h-0 tablet:pb-6 board:h-117.5 board:p-8 board:pb-4"
    >
      <DotGlow role={role} width={342} cx={171} cy={124} radius={170} className="tablet:hidden" />
      <DotGlow role={role} width={628} cx={314} cy={314} radius={220} className="max-tablet:hidden" />
      <p className={`caps text-[11px] board:text-[12px] ${ROLE_TEXT[role]}`}>{name}</p>
      <div data-reveal="print" className="mx-auto mt-5.5 w-45 tablet:mt-3.5 tablet:w-[52%] board:mt-4 board:w-75">
        <SiteArt subject={art} />
      </div>
      <h3 className="mt-6.5 text-[18px]/[1.2] font-[650] tracking-[-0.4px] tablet:mt-5.5 tablet:tracking-[-0.6px] tablet:text-[21px] board:mt-4.5 board:text-[24px]">
        {title}
      </h3>
      <p className="mt-2 text-[12.5px]/[1.55] text-muted tablet:text-[14px] board:text-[14.5px]">{body}</p>
      <div className="mt-auto pt-4 board:pt-2.5">
        <JobPill role={role} icon={job.icon} title={job.title} />
      </div>
    </article>
  );
}

function Restore() {
  return (
    <Section id="restore" room="110vh">
      <H2 className="">A backup is only as good as its restore.</H2>
      <Text className="mt-4 tablet:mt-4.5 tablet:max-w-135 board:mt-2.5 board:max-w-160">
        Pick a version, inspect the files, choose a destination. The overwrite rule is explicit and the dry run is
        one switch away.
      </Text>
      <div className="relative mt-7 grid gap-6 tablet:grid-cols-2 board:mt-11 board:gap-10">
        {LANES.map((lane, i) => (
          <div key={lane.name} data-scene className="grid">
            <Lane index={i} {...lane} />
          </div>
        ))}
        <div className="absolute top-1/2 left-1/2 size-26 -translate-1/2 max-board:hidden">
          <Mark variant="hinge" className="logo-turn size-full" />
        </div>
      </div>
    </Section>
  );
}

/* How it works --------------------------------------------------------- */

const STEPS: Array<{ role: Role; art: string; title: string; body: string }> = [
  { role: 'cloud', art: 'connect', title: LANES[0].title, body: LANES[0].body },
  {
    role: 'device',
    art: 'first',
    title: 'Choose what to protect.',
    body: 'Add folders, tags, include and exclude patterns. Skip unchanged versions, run a dry run, or keep one filesystem.',
  },
  { role: 'green', art: 'done', title: LANES[1].title, body: LANES[1].body },
];

function HowItWorks() {
  return (
    <Section id="how-it-works" room="130vh">
      <Kicker>How it works</Kicker>
      <H2 className={TITLE_GAP}>A backup you can actually recover.</H2>
      <Text className={TEXT_GAP}>Three steps, no new storage account, no proprietary format.</Text>
      <div data-scene="stack" className="mt-7.5 flex flex-col gap-5 tablet:mt-7 laptop:grid laptop:grid-cols-3 laptop:gap-6 board:mt-10">
        {STEPS.map(({ role, art, title, body }, i) => (
          <article
            key={title}
            style={nth(i)}
            className="step rise panel relative isolate min-h-68 overflow-hidden px-6 pt-5.5 pb-6 board:h-140 board:px-8 board:pt-10.5"
          >
            <DotGlow role={role} width={416} cx={208} cy={248} radius={190} className="max-laptop:hidden" />
            <div className="flex items-start justify-between laptop:block">
              <p
                className={`mt-3 text-[48px]/none font-extrabold tracking-[-2px] laptop:mt-0 board:text-[64px] board:tracking-[-3px] ${ROLE_TEXT[role]}`}
              >
                0{i + 1}
              </p>
              <div data-reveal="print" className="w-32.5 laptop:mx-auto laptop:mt-3.5 laptop:w-[62%] board:mt-2.5 board:w-full">
                <SiteArt subject={art} />
              </div>
            </div>
            <h3 className="mt-6 text-[17px]/[1.2] font-[650] tracking-[-0.4px] tablet:text-[21px] tablet:tracking-[-0.6px] laptop:mt-5 board:mt-7 board:text-[24px]">
              {title}
            </h3>
            <p className="mt-2 text-[12px]/[1.55] text-muted tablet:text-[14px] board:text-[14.5px]">{body}</p>
          </article>
        ))}
      </div>
    </Section>
  );
}

/* Storage -------------------------------------------------------------- */

function Storage() {
  return (
    <Section id="storage" className="max-tablet:pb-5 board:pb-5">
      <H2 className="">Works with the storage you already use</H2>
      <div data-scene className="mt-5.5 grid grid-cols-3 gap-y-[11px] tablet:mt-6.5 tablet:gap-y-6 laptop:grid-cols-6 board:mt-9.5">
        {PROVIDERS.map(([key, name], i) => (
          <div key={key} style={nth(i)} className="rise origin-[28px_50%] [--far:180px] [--shrink:0.55] [--step:0.08]">
            <span className="flex size-10 items-center justify-center rounded-[11px] bg-(--tone-provider-tile) inset-ring inset-ring-line tablet:size-14 tablet:rounded-[15.5px]">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={`/icons/providers/${key}.svg`} alt="" className="h-[48%] w-auto" />
            </span>
            <p className="mt-2.5 text-[10px] tablet:text-[14px] tablet:font-semibold board:mt-4 board:text-[13.5px]">
              {name}
            </p>
          </div>
        ))}
      </div>
      <div data-scene className="mt-10.5 flex items-center gap-4 tablet:mt-7.5 board:mt-4 board:gap-5">
        <div className="logo-turn size-10 flex-none tablet:size-14">
          <Mark variant="lane-phone" className="size-full tablet:hidden" />
          <Mark variant="lane" className="size-full max-tablet:hidden" />
        </div>
        <span aria-hidden data-reveal="text" className="dotted-line flex-1" />
      </div>
      <p data-reveal="text" className="mt-6.5 text-[11px] text-faint tablet:mt-4 tablet:text-[14px] board:mt-7 board:text-[13px]">
        SFTP · SMB · WebDAV · local folders
      </p>
    </Section>
  );
}

/* Your storage, your rules ---------------------------------------------- */

const BULLETS = [
  ['Encrypted backups', 'open format · keys in your encrypted vault'],
  ['Use your own storage', 'cloud, network folder, or local folder'],
  ['Offline first', 'local backups work without the sync service'],
  ['No lock-in', 'your backups stay readable outside Syncter'],
];

/** When a part of the diagram comes, from 0 to 1 of its scene. */
const at = (moment: number) => ({ '--at': moment }) as CSSProperties;

/** One end of the line in the diagram. It is as wide as its tile; the words reach over the line. */
function DiagramEnd({ icon, role, title, note, right = false }: { icon: LucideIcon; role: Role; title: string; note: string; right?: boolean }) {
  return (
    <div style={at(right ? 0.3 : 0)} className={`part flex w-11 flex-none flex-col whitespace-nowrap board:w-14 ${right ? 'items-end' : 'items-start'}`}>
      <p className="text-[12px] font-semibold tablet:text-[13px]">{title}</p>
      <Tile icon={icon} role={role} className="mt-1.5 size-11 rounded-xl board:size-14 board:rounded-[15.5px]" />
      <p className="mt-3 font-mono text-[8.5px] text-muted tablet:text-[10px]">{note}</p>
    </div>
  );
}

const Arrow = ({ className = '' }: { className?: string }) => (
  <svg viewBox="0 0 8 8" className={`size-2 flex-none fill-muted ${className}`}>
    <path d="M0 0 L8 4 L0 8 Z" />
  </svg>
);

function LocalFirstDiagram() {
  return (
    <div data-scene className="panel self-start px-6 pt-7 pb-5 board:mt-25 board:px-10 board:pt-10">
      <div className="flex">
        <DiagramEnd icon={Laptop} role="device" title="This device" note="backup engine" />
        <div aria-hidden style={at(0.15)} className="part part-line mt-10.5 flex flex-1 items-center self-start board:mt-12.5">
          <Arrow className="rotate-180" />
          <span className="dotted-line flex-1" />
          <Arrow />
        </div>
        <DiagramEnd icon={Cloud} role="cloud" title="Your storage" note="encrypted backup" right />
      </div>
      <div
        aria-hidden
        style={at(0.45)}
        className="part part-drop relative mx-auto mt-2 h-21.5 w-px bg-[linear-gradient(to_bottom,var(--tone-faint)_50%,transparent_50%)] bg-size-[1px_8px] board:mt-px board:h-25"
      >
        <span className="absolute top-7.5 left-3 font-mono text-[9px] text-faint board:top-9">optional</span>
      </div>
      <div style={at(0.6)} className="part mx-auto h-21.5 w-55 rounded-[10px] bg-canvas px-5 pt-4.5 inset-ring inset-ring-line tablet:w-62 board:h-22.5 board:w-55">
        <p className="text-[12px] font-semibold tablet:text-[14px] board:text-[12px]">Syncter sync service</p>
        <p className="mt-1 text-[9px] text-muted tablet:text-[12px] board:text-[9px]">accounts · settings · backup details</p>
      </div>
      <p style={at(0.75)} className="part mt-5.5 text-[11px] text-muted tablet:text-[14px] board:mt-8 board:text-[11px]">Backups never travel through the sync service.</p>
    </div>
  );
}

function LocalFirst() {
  return (
    <Section className="grid gap-9.5 max-tablet:pb-8 laptop:grid-cols-2 laptop:gap-12 board:grid-cols-[1fr_608px] board:pb-11.5">
      <div>
        <Kicker>Your storage, your rules</Kicker>
        <H2 large className={TITLE_GAP}>
          Your storage. <br className="tablet:hidden" />
          Your rules.
        </H2>
        <Text className="mt-3 tablet:mt-4.5 board:mt-6 board:max-w-140 board:text-[15.5px]!">
          Syncter is local-first. Backup execution stays on your device. The account server handles sign-in and holds
          locked copies of your keys and settings — it does not run backups or store your backed-up files.
        </Text>
        <ul className="mt-8 flex flex-col gap-4.5 tablet:mt-6 board:mt-14 board:gap-7">
          {BULLETS.map(([title, body], i) => (
            <li
              key={title}
              data-reveal="text"
              style={nth(i)}
              className="relative pl-5 before:absolute before:top-1.5 before:left-1 before:size-[5px] before:rounded-full before:bg-ink tablet:before:top-[7px] tablet:before:size-1.5 board:pl-6"
            >
              <p className="text-[12.5px] font-semibold tablet:text-[14px]">{title}</p>
              <p className="text-[10px] text-muted tablet:mt-0.5 tablet:text-[14px] board:text-[11.5px]">{body}</p>
            </li>
          ))}
        </ul>
      </div>
      <LocalFirstDiagram />
    </Section>
  );
}

/* Open by design --------------------------------------------------------- */

const SPECS = [
  ['Open format', 'documented, encrypted, deduplicated versions'],
  ['Native engine', 'runs on this device, not a web service'],
  ['Local-first', 'local backups work without sync'],
  ['Encrypted', 'keys stay in your encrypted vault'],
  ['No lock-in', 'your backups stay readable outside Syncter'],
  ['Any device', 'macOS, Windows, Linux, iOS, Android, web'],
];

function OpenByDesign() {
  return (
    <Section id="security" className="max-tablet:pb-4.5 board:pb-3">
      <Kicker>Open by design</Kicker>
      <H2 className={TITLE_GAP}>Open where it matters.</H2>
      <Text className={TEXT_GAP}>A documented backup format, a native engine, and no opaque storage layer.</Text>
      <div className="mt-7 grid gap-7.5 laptop:grid-cols-[1fr_0.9fr] laptop:items-center laptop:gap-10 board:mt-10 board:grid-cols-[690px_440px] board:items-start board:justify-between">
        <dl className="grid gap-4.5 tablet:grid-cols-2 tablet:gap-x-7 tablet:gap-y-5.5 board:gap-x-7.5 board:gap-y-13.5">
          {SPECS.map(([name, text], i) => (
            <div key={name} data-reveal="text" style={nth(i % 2)}>
              <dt className="font-mono text-[11px] tracking-[1px] board:text-[12px]">{name}</dt>
              <dd className="mt-0.5 text-[11px] text-muted tablet:mt-2 tablet:text-[14px] board:text-[12.5px]/[1.55]">{text}</dd>
            </div>
          ))}
        </dl>
        <div data-scene className="mx-auto w-60 max-tablet:order-first tablet:w-full tablet:max-w-100 board:-mt-2.5 board:max-w-none">
          <div className="rise [--far:120px] [--shrink:0.45] [--span:1]">
            <div data-reveal="print">
              <SiteArt subject="protected" />
            </div>
          </div>
        </div>
      </div>
    </Section>
  );
}

/* Platforms -------------------------------------------------------------- */

const PLATFORMS = [
  ['macOS', 'native'],
  ['Windows', 'native'],
  ['Linux', 'native'],
  ['iOS', 'native'],
  ['Android', 'native'],
  ['Web', 'standalone / embedded'],
];

function Platforms() {
  return (
    <Section className="board:pb-8">
      <Kicker>One product, honest runtimes</Kicker>
      <H2 className="mt-4 tablet:mt-3 board:mt-5">
        Native where it should be. <br className="max-tablet:hidden max-board:hidden" />
        Web where it can be.
      </H2>
      <Text className="mt-3 tablet:mt-4.5 tablet:max-w-135 board:mt-6 board:max-w-190">
        Full filesystem backup and recovery on native desktop and mobile. Web supports remote backups, browser-upload
        backup and browser-safe recovery.
      </Text>
      <div data-scene className="mt-10 grid grid-cols-2 gap-4 tablet:mt-6.5 laptop:grid-cols-3 board:mt-17 board:gap-6">
        {PLATFORMS.map(([name, kind], i) => (
          <div
            key={name}
            style={nth((i % 3) + Math.floor(i / 3))}
            className="rise panel flex h-20 flex-col justify-center gap-1 px-4 tablet:h-26 tablet:px-6 board:h-28"
          >
            <p className="text-[15px] font-[650] tracking-[-0.4px] tablet:text-[21px] board:text-[22px]">{name}</p>
            <p className="font-mono text-[8.5px] tracking-[0.8px] text-muted tablet:text-[10px] tablet:tracking-[1px]">{kind}</p>
          </div>
        ))}
      </div>
    </Section>
  );
}

/* Get early access --------------------------------------------------------- */

function EarlyAccess() {
  return (
    <Section id="early-access" className="mb-28 tablet:mb-14 board:mb-35">
      <div data-scene>
        <div className="rise panel relative isolate min-h-93 overflow-hidden px-7 pt-9 pb-7 [--far:220px] [--lean:30deg] [--shrink:0.3] [--span:0.9] tablet:min-h-65 tablet:px-10 tablet:py-11 board:h-78 board:pt-16">
          <div className="cta-mark absolute -top-12.5 -right-24.5 -z-1 size-75 opacity-16 tablet:-top-5 tablet:right-0 tablet:size-80 board:-top-17.5 board:-right-23.5 board:size-140">
            <Mark variant="cta" className="size-full" />
          </div>
          <h2
            data-reveal="words"
            className="text-[28px]/[1.12] font-semibold tracking-[-1.1px] tablet:text-[35px] tablet:tracking-[-1.4px] board:text-[40px] board:tracking-[-1.6px]"
          >
            <Words>Set up your first backup.</Words>
          </h2>
          <p data-reveal="text" className="mt-4 text-[12px]/[1.55] text-muted tablet:text-[15px] board:mt-2">
            Start with a folder on this device, or connect the storage you already use.
          </p>
          <SiteButton size="hero" dots className="mt-11 tablet:mt-5.5 board:mt-11.5" />
          <p data-reveal="text" className="mt-4 text-[10.5px] text-faint tablet:text-[14px] board:mt-5 board:text-[11px]">
            No pricing announced.
          </p>
        </div>
      </div>
    </Section>
  );
}

export default function Landing() {
  return (
    <div className="overflow-x-clip bg-canvas text-ink">
      <SiteHeader dots />
      <main>
        <Hero />
        <Restore />
        <HowItWorks />
        <Storage />
        <LocalFirst />
        <OpenByDesign />
        <Platforms />
        <EarlyAccess />
      </main>
      <SiteFooter />
      <Motion />
    </div>
  );
}
