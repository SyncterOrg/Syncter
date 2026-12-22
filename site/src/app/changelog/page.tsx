import type { Metadata } from 'next';
import { ChangelogIndex } from '@/components/ChangelogIndex';
import { SiteShell } from '@/components/SiteShell';
import { getChangelogEntries } from '@/lib/changelog';

export const metadata: Metadata = {
  title: 'Changelog & blog',
  description:
    'Release notes and notes from the Syncter team, in one place. Filter by Releases, Privacy, Guides or Engineering.',
  alternates: { canonical: '/changelog/' },
  openGraph: {
    title: 'Releases and field notes',
    description: 'Release notes and notes from the Syncter team, in one place.',
    url: '/changelog/',
    images: [{ url: '/og/changelog.png', width: 1200, height: 630, alt: 'Syncter changelog and blog' }],
  },
  twitter: { card: 'summary_large_image', images: ['/og/changelog.png'] },
};

export default async function ChangelogPage() {
  const entries = await getChangelogEntries();
  return (
    <SiteShell>
      <div className="site-container cl-page">
        <section className="cl-hero" aria-labelledby="cl-title">
          <p className="site-kicker site-kicker-cloud">CHANGELOG &amp; BLOG</p>
          <h1 id="cl-title" className="site-h1 cl-h1">
            Releases and field notes.
          </h1>
          <p className="site-lede cl-lede">
            Release notes and notes from the team, in one place. Filter by what you want to read.
          </p>
          <div className="dl-rule" aria-hidden />
        </section>
        <ChangelogIndex entries={entries} />
      </div>
    </SiteShell>
  );
}
