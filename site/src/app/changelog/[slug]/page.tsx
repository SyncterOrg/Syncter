import type { Metadata } from 'next';
import type { ComponentType, ReactNode } from 'react';
import { notFound } from 'next/navigation';
import { articleMdxComponents } from '@/components/ArticleMdx';
import { ArticleToc, type ArticleTocItem } from '@/components/ArticleToc';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { Container } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';
import {
  CATEGORY_ROLE,
  changelogSource,
  formatChangelogDate,
  getChangelogEntries,
  loadChangelogData,
  readingTimeMinutes,
  slugFromUrl,
} from '@/lib/changelog';
import { ROLE_TEXT } from '@/lib/roles';

type PageProps = { params: Promise<{ slug: string }> };

export function generateStaticParams() {
  return changelogSource.getPages().map((page) => ({ slug: slugFromUrl(page.url) }));
}

export async function generateMetadata({ params }: PageProps): Promise<Metadata> {
  const { slug } = await params;
  const page = changelogSource.getPage([slug]);
  if (!page) return {};
  const data = await loadChangelogData(page);
  return {
    title: data.title,
    description: data.summary,
    alternates: { canonical: `/changelog/${slug}/` },
    openGraph: {
      type: 'article',
      title: data.title ?? 'Syncter changelog',
      description: data.summary,
      url: `/changelog/${slug}/`,
      publishedTime: data.date,
      images: [
        {
          url: '/og/changelog-article.png',
          width: 1200,
          height: 630,
          alt: data.title ?? 'Syncter changelog',
        },
      ],
    },
    twitter: { card: 'summary_large_image', images: ['/og/changelog-article.png'] },
  };
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div>
      <dt className="font-mono text-[9px] tracking-[0.4px] text-faint uppercase">{label}</dt>
      <dd className="mt-1 text-[12.5px] text-ink">{children}</dd>
    </div>
  );
}

export default async function ChangelogArticlePage({ params }: PageProps) {
  const { slug } = await params;
  const page = changelogSource.getPage([slug]);
  if (!page) notFound();
  const data = await loadChangelogData(page);
  const MDX = data.body as ComponentType<{ components: typeof articleMdxComponents }>;
  const entries = await getChangelogEntries();
  const entry = entries.find((item) => item.slug === slugFromUrl(page.url)) ?? entries.find((item) => item.slug === slug);
  const category = entry?.category ?? 'Engineering';
  const date = entry?.date ?? data.date ?? '';
  const dateLabel = formatChangelogDate(date);
  const readTime = readingTimeMinutes(slug);
  const rawToc = (data.toc ?? []) as unknown as ArticleTocItem[];
  const tocItems = rawToc.filter((item) => item.depth === 2);
  const shownToc = tocItems.length ? tocItems : rawToc;

  return (
    <SiteShell>
      <Container className="grid grid-cols-[200px_minmax(0,860px)] items-start gap-20 pt-7 pb-17.5 max-desktop:grid-cols-1 max-desktop:gap-0 max-tablet:pt-4 max-tablet:pb-13.5">
        <aside className="max-desktop:hidden" aria-label="Article details">
          <p className="caps text-[9px]/[1.2] tracking-[1.3px] text-subtle">Article</p>
          <dl className="mt-6.5 flex flex-col gap-3.5">
            <Fact label="Published">{dateLabel}</Fact>
            <Fact label="Reading time">{readTime} min</Fact>
            <Fact label="Author">Syncter team</Fact>
          </dl>
          <div aria-hidden className="my-5.5 h-px bg-line" />
          <ArticleToc items={shownToc} />
        </aside>

        <article className="min-w-0">
          <p className={`caps text-[9.5px] max-tablet:text-[10px] max-tablet:tracking-[1.3px] ${ROLE_TEXT[CATEGORY_ROLE[category]]}`}>
            {category}
            {category === 'Releases' ? ' · pre-release' : ''} · {readTime} min read
          </p>
          <h1 className="mt-3.5 text-[48px]/[1.06] font-[650] tracking-[-2.1px] max-tablet:mt-3 max-tablet:text-[32px] max-tablet:tracking-[-1.4px]">
            {data.title}
          </h1>
          <p className="mt-4 max-w-190 text-[16.5px]/[1.6] text-muted max-tablet:mt-3.5 max-tablet:text-[14px]">{data.summary}</p>
          <p className="mt-3.5 font-mono text-[10px] tracking-[0.5px] text-faint tablet:hidden">
            {dateLabel} · {readTime} MIN READ
          </p>
          <div aria-hidden className="mt-6.5 h-px bg-line max-tablet:mt-5.5" />
          {entry?.art ? (
            <div className="panel relative isolate mt-9 flex h-90 items-center justify-center overflow-hidden p-6 max-tablet:mt-5.5 max-tablet:h-55 max-tablet:p-4">
              <DotGlow role="cloud" width={860} cx={430} cy={170} radius={280} className="max-tablet:hidden" />
              <DotGlow role="cloud" width={342} cx={171} cy={100} radius={160} className="tablet:hidden" />
              <SiteArt subject={entry.art} className="w-80 max-tablet:w-40" />
            </div>
          ) : null}
          <div className="article-prose mt-9 max-w-195 max-tablet:mt-7">
            <MDX components={articleMdxComponents} />
          </div>
        </article>
      </Container>
    </SiteShell>
  );
}
