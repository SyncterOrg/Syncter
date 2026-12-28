import type { Metadata } from 'next';
import { ChangelogIndex } from '@/components/ChangelogIndex';
import { Container, Kicker, Lede } from '@/components/SiteParts';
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
      <Container className="pt-9 pb-16 max-tablet:pt-4 max-tablet:pb-13.5">
        <section aria-labelledby="cl-title">
          <Kicker>Changelog &amp; blog</Kicker>
          <h1
            id="cl-title"
            className="mt-3 text-[52px]/[1.06] font-[650] tracking-[-2.3px] max-tablet:text-[34px] max-tablet:tracking-[-1.5px]"
          >
            Releases and field notes.
          </h1>
          <Lede className="mt-5 max-w-155 max-tablet:mt-3.5">
            Release notes and notes from the team, in one place. Filter by what you want to read.
          </Lede>
          <div aria-hidden className="mt-10.5 h-px bg-line max-tablet:mt-6" />
        </section>
        <ChangelogIndex entries={entries} />
      </Container>
    </SiteShell>
  );
}
