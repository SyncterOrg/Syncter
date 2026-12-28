import type { ReactNode } from 'react';
import Link from 'next/link';
import { BookOpen, HardDriveUpload, Hammer, Network, RotateCcw, SquareTerminal, type LucideIcon } from 'lucide-react';
import type { DocSet } from '@/lib/source';
import { TUTORIALS, type TutorialName } from '@/lib/tutorials';
import { AppScreen } from '../AppScreen';
import { SiteButton } from '../SiteButton';
import { Tutorial } from './Tutorial';

type Guide = { slug: string; title: string; text: string; icon: LucideIcon; role: string };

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

export function DocsHome({ set, children }: { set: DocSet; children?: ReactNode }) {
  const { title, text, second, guides } = HOME[set];
  const base = `/docs/${set}`;
  return (
    <div className="docs-home">
      <section className="docs-band">
        <div className="docs-band-copy">
          <p className="docs-kicker">{set === 'guide' ? 'Guide' : 'Developer docs'}</p>
          <h1>
            {title[0]}
            <br />
            {title[1]}
          </h1>
          <p>{text}</p>
          <div className="docs-band-actions">
            <SiteButton label="Start here" href={`${base}/${guides[0].slug}`} size="sm" />
            <SiteButton label={second.label} href={`${base}/${second.slug}`} kind="secondary" size="sm" />
          </div>
        </div>
        {set === 'guide' ? (
          <div className="docs-band-art" aria-hidden>
            <AppScreen device="desktop" name="backup" dark />
            <AppScreen device="phone" name="running" dark />
          </div>
        ) : (
          <pre className="docs-band-terminal">
            <code>{TERMINAL.join('\n')}</code>
          </pre>
        )}
      </section>

      {set === 'guide' ? (
        <section aria-labelledby="live-tutorials">
          <div className="docs-home-head">
            <div>
              <p className="docs-kicker docs-kicker-guide">See it in action</p>
              <h2 id="live-tutorials">Live tutorials</h2>
            </div>
            <Link href={`${base}/tutorials`}>All tutorials →</Link>
          </div>
          <div className="docs-cards">
            {(Object.keys(TUTORIALS) as TutorialName[]).map((name) => (
              <Link key={name} href={`${base}/tutorials#${name}`} className="docs-card">
                <Tutorial name={name} />
                <span className="docs-card-row">
                  <span>
                    <b>{TUTORIALS[name].title}</b>
                    <small>{TUTORIALS[name].description}</small>
                  </span>
                  <i aria-hidden>→</i>
                </span>
              </Link>
            ))}
          </div>
        </section>
      ) : null}

      <nav className="docs-cards" aria-label="Start here">
        {guides.map(({ slug, title: name, text: about, icon: Icon, role }, i) => (
          <Link key={slug} href={`${base}/${slug}`} className="docs-card docs-card-row docs-card-guide">
            <span className={`docs-card-tile dl-tile-${role}`} aria-hidden>
              <Icon width={19} height={19} strokeWidth={2} />
            </span>
            <span>
              <b>{name}</b>
              <small>{about}</small>
            </span>
            <em aria-hidden>0{i + 1}</em>
          </Link>
        ))}
      </nav>
      {children}
    </div>
  );
}
