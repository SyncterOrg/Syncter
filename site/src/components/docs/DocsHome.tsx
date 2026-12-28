import type { ReactNode } from 'react';
import Link from 'next/link';
import { BookOpen, HardDriveUpload, Hammer, Network, RotateCcw, SquareTerminal, type LucideIcon } from 'lucide-react';
import type { Role } from '@/lib/fig';
import { ROLE_TILE } from '@/lib/roles';
import type { DocSet } from '@/lib/source';
import { TUTORIALS, type TutorialName } from '@/lib/tutorials';
import { AppScreen } from '../AppScreen';
import { SiteButton } from '../SiteButton';
import { Tutorial } from './Tutorial';

type Guide = { slug: string; title: string; text: string; icon: LucideIcon; role: Role };

const HOME: Record<
  DocSet,
  { title: [string, string]; text: string; second: { label: string; slug: string }; guides: Guide[] }
> = {
  guide: {
    title: ['Set up. Back up.', 'Recover.'],
    text: 'Short guides and live tutorials for every Syncter flow.',
    second: { label: 'Watch tutorials', slug: 'tutorials' },
    guides: [
      { slug: 'getting-started', title: 'Getting started', text: 'First launch, accounts, main screens.', icon: BookOpen, role: 'cloud' },
      { slug: 'set-up-a-backup', title: 'Set up a backup', text: 'Where it lives and what to protect.', icon: HardDriveUpload, role: 'device' },
      { slug: 'recover-files', title: 'Recover files', text: 'Restore a version, folder, or file.', icon: RotateCcw, role: 'green' },
    ],
  },
  developer: {
    title: ['Build it. Test it.', 'Host it yourself.'],
    text: 'The app, the Go engine, the command line, and the sync server.',
    second: { label: 'Command line', slug: 'cli-guide' },
    guides: [
      { slug: 'build-and-run', title: 'Build and run', text: 'Toolchain and platform builds.', icon: Hammer, role: 'device' },
      { slug: 'architecture', title: 'Architecture', text: 'Client, engine, and sync server.', icon: Network, role: 'violet' },
      { slug: 'cli-guide', title: 'Command-line guide', text: 'Use Syncter without the app.', icon: SquareTerminal, role: 'green' },
    ],
  },
};

const TERMINAL = [
  'git clone --recurse-submodules \\',
  '  https://github.com/SyncterOrg/Syncter.git',
  'cd Syncter && ./regen_all.sh',
  'cd frontend && flutter run',
];

const CARDS = 'mt-4 grid grid-cols-3 gap-4 max-[861px]:grid-cols-1';
const CARD = 'panel overflow-hidden hover:inset-ring hover:inset-ring-faint';
const CARD_TITLE = 'block text-[13.5px] font-[650]';
const CARD_TEXT = 'mt-[3px] block text-[11.5px] text-muted';

/** The dark night sky with a dot screen behind the title. */
const SKY = {
  background: [
    'radial-gradient(#ffffff33 0.8px, transparent 0.9px) 0 0 / 16px 16px',
    'radial-gradient(ellipse 60% 80% at 78% 28%, #2f7bf680, transparent 62%)',
    'radial-gradient(ellipse 50% 60% at 30% 100%, #7c3aed59, transparent 65%)',
    '#060910',
  ].join(', '),
};

export function DocsHome({ set, children }: { set: DocSet; children?: ReactNode }) {
  const { title, text, second, guides } = HOME[set];
  const base = `/docs/${set}`;
  return (
    <div className="mx-auto max-w-280 px-10 pt-6.5 pb-16 max-[861px]:px-5 max-[861px]:pt-5 max-[861px]:pb-14">
      <section className="relative min-h-72 overflow-hidden rounded-3xl text-white" style={SKY}>
        <div className="relative z-1 w-102.5 max-w-full pt-11.5 pl-9.5 max-[861px]:px-6 max-[861px]:pt-8 max-[861px]:pb-7">
          <p className="caps text-[10px]/[1.2] text-[#8ad1ff] max-desktop:text-[8.5px]">
            {set === 'guide' ? 'Guide' : 'Developer docs'}
          </p>
          <h1 className="mt-3.5 mb-[13px] text-[42px]/[1.02] font-[660] tracking-[-2px] max-[861px]:text-[36px]">
            {title[0]}
            <br />
            {title[1]}
          </h1>
          <p className="text-[14px]/[1.5] text-white/65">{text}</p>
          <div className="mt-5 flex flex-wrap gap-2.5">
            <SiteButton label="Start here" href={`${base}/${guides[0].slug}`} size="sm" />
            <SiteButton label={second.label} href={`${base}/${second.slug}`} kind="glass" size="sm" />
          </div>
        </div>
        {set === 'guide' ? (
          <div className="max-[861px]:relative max-[861px]:h-52.5" aria-hidden>
            <AppScreen
              device="desktop"
              name="backup"
              dark
              className="absolute top-10.5 right-8.5 w-110 -rotate-[1.5deg] max-[1241px]:-right-22.5 max-[861px]:top-3.5 max-[861px]:right-auto max-[861px]:left-24"
            />
            <AppScreen
              device="phone"
              name="running"
              dark
              className="absolute top-11 right-112 w-33.5 rotate-[2.6deg] max-[1241px]:hidden max-[861px]:top-1.5 max-[861px]:right-auto max-[861px]:left-6 max-[861px]:block max-[861px]:w-29.5"
            />
          </div>
        ) : (
          <pre className="absolute top-1/2 right-9.5 -translate-y-1/2 rounded-[14px] bg-black/70 px-7 py-6 text-[12.5px]/[2] text-[#e9edf4] ring ring-white/18 max-[861px]:static max-[861px]:mx-6 max-[861px]:mb-7 max-[861px]:translate-none max-[861px]:overflow-x-auto max-[861px]:px-4.5 max-[861px]:py-4 max-[861px]:text-[11px]">
            <code>{TERMINAL.join('\n')}</code>
          </pre>
        )}
      </section>

      {set === 'guide' ? (
        <section aria-labelledby="live-tutorials">
          <div className="mt-6.5 flex items-end justify-between">
            <div>
              <p className="caps text-[10px]/[1.2] text-cloud max-desktop:text-[8.5px]">See it in action</p>
              <h2 id="live-tutorials" className="mt-2 text-[25px]/[1.2] font-[650] tracking-[-0.8px]">
                Live tutorials
              </h2>
            </div>
            <Link href={`${base}/tutorials`} className="text-[12.5px] font-semibold text-cloud">
              All tutorials →
            </Link>
          </div>
          <div className={CARDS}>
            {(Object.keys(TUTORIALS) as TutorialName[]).map((name) => (
              <Link key={name} href={`${base}/tutorials#${name}`} className={CARD}>
                <Tutorial name={name} framed={false} />
                <span className="flex items-center gap-[13px] px-4 pt-[13px] pb-[15px]">
                  <span>
                    <b className={CARD_TITLE}>{TUTORIALS[name].title}</b>
                    <small className={CARD_TEXT}>{TUTORIALS[name].description}</small>
                  </span>
                  <span aria-hidden className="ml-auto text-cloud">
                    →
                  </span>
                </span>
              </Link>
            ))}
          </div>
        </section>
      ) : null}

      <nav className={CARDS} aria-label="Start here">
        {guides.map(({ slug, title: name, text: about, icon: Icon, role }, i) => (
          <Link key={slug} href={`${base}/${slug}`} className={`flex items-center gap-[13px] p-4.5 ${CARD}`}>
            <span aria-hidden className={`grid size-9.5 flex-none place-items-center rounded-[11px] text-white ${ROLE_TILE[role]}`}>
              <Icon width={19} height={19} strokeWidth={2} />
            </span>
            <span>
              <b className={CARD_TITLE}>{name}</b>
              <small className={CARD_TEXT}>{about}</small>
            </span>
            <span aria-hidden className="ml-auto font-mono text-[10px] text-faint">
              0{i + 1}
            </span>
          </Link>
        ))}
      </nav>
      {children}
    </div>
  );
}
