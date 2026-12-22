import type { Metadata } from 'next';
import type React from 'react';
import { notFound } from 'next/navigation';
import { articleMdxComponents } from '@/components/ArticleMdx';
import { ArticleToc, type ArticleTocItem } from '@/components/ArticleToc';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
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

export default async function ChangelogArticlePage({ params }: PageProps) {
  const { slug } = await params;
  const page = changelogSource.getPage([slug]);
  if (!page) notFound();
  const data = await loadChangelogData(page);
  const MDX = data.body as React.ComponentType<{ components: typeof articleMdxComponents }>;
  const entries = await getChangelogEntries();
  const entry = entries.find((item) => item.slug === slugFromUrl(page.url)) ?? entries.find((item) => item.slug === slug);
  const category = entry?.category ?? 'Engineering';
  const role = CATEGORY_ROLE[category];
  const prerelease = category === 'Releases';
  const date = entry?.date ?? data.date ?? '';
  const dateLabel = formatChangelogDate(date);
  const readTime = readingTimeMinutes(slug);
  const rawToc = (data.toc ?? []) as unknown as ArticleTocItem[];
  const tocItems = rawToc.filter((item) => item.depth === 2);
  const shownToc = tocItems.length ? tocItems : rawToc;

  return (
    <SiteShell>
      <div className="site-container cl-article-wrap">
        <aside className="cl-article-rail" aria-label="Article details">
          <p className="site-cap cl-rail-kicker">ARTICLE</p>
          <dl className="cl-rail-meta">
            <div>
              <dt>Published</dt>
              <dd>{dateLabel}</dd>
            </div>
            <div>
              <dt>Reading time</dt>
              <dd>{readTime} min</dd>
            </div>
            <div>
              <dt>Author</dt>
              <dd>Syncter team</dd>
            </div>
          </dl>
          <div className="cl-rail-rule" aria-hidden />
          <ArticleToc items={shownToc} />
        </aside>

        <article className="cl-article">
          <div className="cl-article-head">
            <p className={`site-kicker cl-article-kicker cl-text-${role}`}>
              {category.toUpperCase()}
              {prerelease ? ' · PRE-RELEASE' : ''} · {readTime} MIN READ
            </p>
            <h1 className="cl-article-title">{data.title}</h1>
            <p className="cl-article-lede">{data.summary}</p>
            <p className="cl-article-mobile-meta">
              {dateLabel} · {readTime} MIN READ
            </p>
          </div>
          <div className="dl-rule cl-article-rule" aria-hidden />
          {entry?.art ? (
            <div className="cl-article-artcard sec-glow">
              <DotGlow
                role="cloud"
                width={860}
                height={360}
                cx={430}
                cy={170}
                radius={280}
                className="glow-desktop"
              />
              <DotGlow
                role="cloud"
                width={342}
                height={220}
                cx={171}
                cy={100}
                radius={160}
                className="glow-mobile"
              />
              <SiteArt subject={entry.art} className="cl-article-art" />
            </div>
          ) : null}
          <div className="cl-prose">
            <MDX components={articleMdxComponents} />
          </div>
        </article>
      </div>
    </SiteShell>
  );
}
