import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import type { ReturnTypeOfSource } from '@/lib/source-types';
import { DOC_TAGS, docEntries, findDocEntry, pageSet, normalizeUrl } from '@/lib/source';
import { docsMdxComponents } from './docs/DocsMdx';
import { DocsHome } from './docs/DocsHome';
import { DocsToc, type TocItem } from './docs/DocsToc';

function formatMonthYear(iso: string): string {
  const date = new Date(`${iso}T00:00:00Z`);
  if (Number.isNaN(date.getTime())) return iso;
  return date.toLocaleString('en-US', { month: 'short', year: 'numeric', timeZone: 'UTC' });
}

function gitDate(relativePath: string): string {
  try {
    const repo = path.resolve(process.cwd(), '..');
    const out = execSync(`git log -1 --format=%cs -- ${JSON.stringify(relativePath)}`, {
      cwd: repo,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
    if (/^\d{4}-\d{2}-\d{2}$/.test(out)) return out;
  } catch {
    // Fall through to today's date when git history is unavailable.
  }
  return new Date().toISOString().slice(0, 10);
}

function readTimeMinutes(text: string): number {
  const body = text.replace(/^---[\s\S]*?---\s*/, '');
  const plain = body
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`[^`]*`/g, ' ')
    .replace(/[#>*_\-|[\]():]/g, ' ');
  const words = plain.trim().split(/\s+/).filter(Boolean).length;
  return Math.max(1, Math.round(words / 200));
}

export async function DocsPageView({
  source,
  params,
}: {
  source: { getPage(slug?: string[]): ReturnTypeOfSource; getPages(): ReturnTypeOfSource[] };
  params: Promise<{ slug?: string[] }>;
}) {
  const { slug } = await params;
  const page = source.getPage(slug);
  if (!page) notFound();
  const data = await page.data.load();
  const MDX = data.body;
  const set = pageSet(page.url);
  const entry = findDocEntry(set, page.url);
  if (!entry) notFound();

  if (entry.slug === 'index') {
    return (
      <DocsHome set={set}>
        {set === 'developer' ? (
          <div className="docs-prose docs-home-prose">
            <MDX components={docsMdxComponents} />
          </div>
        ) : null}
      </DocsHome>
    );
  }

  const entries = docEntries(set);
  const position = entries.findIndex((item) => normalizeUrl(item.url) === normalizeUrl(entry.url));
  const prev = position > 0 ? entries[position - 1] : null;
  const next = position >= 0 && position < entries.length - 1 ? entries[position + 1] : null;

  const relativePath = `site/content/${set}/${entry.slug}.mdx`;
  const updated = formatMonthYear(gitDate(relativePath));
  let readTime = 1;
  try {
    const filePath = path.join(process.cwd(), 'content', set, `${entry.slug}.mdx`);
    readTime = readTimeMinutes(fs.readFileSync(filePath, 'utf8'));
  } catch {
    readTime = 1;
  }

  const tocItems = ((data.toc ?? []) as TocItem[]).filter(
    (item: TocItem) => item.depth === 2,
  );
  const shownToc = tocItems.length ? tocItems : ((data.toc ?? []) as TocItem[]);
  const tags = DOC_TAGS[entry.slug] ?? [];
  const setLabel = set === 'consumer' ? 'Consumer' : 'Developer';

  return (
    <div className="docs-content-grid">
      <article className="docs-article">
        <div className={`docs-kicker docs-kicker-${set}`}>
          {setLabel} / {entry.group}
        </div>
        <h1 className="docs-title">{page.data.title}</h1>
        {page.data.description ? <p className="docs-lede">{page.data.description}</p> : null}
        {tags.length ? (
          <div className="docs-tags">
            {tags.map((tag, index) => (
              <span key={tag} className={`docs-tag docs-tag-${index % 2 === 0 ? 'cloud' : 'violet'}`}>
                {tag.toUpperCase()}
              </span>
            ))}
          </div>
        ) : null}
        <p className="docs-updated">
          <span>Updated {updated}</span>
          <span>{readTime} min read</span>
        </p>
        <div className="docs-prose">
          <MDX components={docsMdxComponents} />
        </div>
        {prev || next ? (
          <nav className="docs-pager" aria-label="Previous and next pages">
            {prev ? (
              <Link href={prev.url} className="docs-pager-card docs-pager-prev">
                <span className="docs-pager-label">← PREVIOUS</span>
                <span className="docs-pager-title">{prev.navTitle}</span>
              </Link>
            ) : (
              <span className="docs-pager-spacer" aria-hidden />
            )}
            {next ? (
              <Link href={next.url} className="docs-pager-card docs-pager-next">
                <span className="docs-pager-label">NEXT →</span>
                <span className="docs-pager-title">{next.navTitle}</span>
              </Link>
            ) : (
              <span className="docs-pager-spacer" aria-hidden />
            )}
          </nav>
        ) : null}
      </article>
      <aside className="docs-toc-col">
        <DocsToc items={shownToc} />
      </aside>
    </div>
  );
}
