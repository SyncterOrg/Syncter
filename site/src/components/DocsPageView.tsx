import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import type { ReturnTypeOfSource } from '@/lib/source-types';
import { DOC_TAGS, docEntries, findDocEntry, pageSet, normalizeUrl, type DocEntry } from '@/lib/source';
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

function PagerCard({ entry, label }: { entry: DocEntry; label: string }) {
  return (
    <Link
      href={entry.url}
      className="panel flex min-h-18 min-w-0 flex-col justify-center gap-2 px-4.5 py-[13px] hover:inset-ring hover:inset-ring-faint max-desktop:min-h-16 max-desktop:px-4 max-desktop:py-3"
    >
      <span className="caps text-[8.5px]/[1.2] text-subtle max-desktop:text-[8px]">{label}</span>
      <span className="text-[14px]/[1.3] font-semibold tracking-[-0.2px] wrap-anywhere text-ink max-desktop:text-[13px]">
        {entry.navTitle}
      </span>
    </Link>
  );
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
          <div className="docs-prose max-w-172">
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
  const setLabel = set === 'guide' ? 'Guide' : 'Developer';

  return (
    <div className="grid items-start justify-center gap-12 px-10 pt-9 pb-16 board:grid-cols-[minmax(0,688px)_280px] max-desktop:px-6 max-desktop:pt-7 max-desktop:pb-14">
      <article className="w-full min-w-0 max-board:mx-auto max-board:max-w-172 min-[1280px]:max-board:px-10 tablet:max-desktop:px-10 tablet:max-desktop:pt-8 tablet:max-desktop:pb-16">
        <div className={`caps text-[10px]/[1.2] max-desktop:text-[8.5px] ${set === 'guide' ? 'text-cloud' : 'text-violet'}`}>
          {setLabel} / {entry.group}
        </div>
        <h1 className="mt-3 text-[46px]/[1.03] font-[660] tracking-[-2.1px] max-desktop:text-[36px] max-desktop:tracking-[-1.5px] max-tablet:text-[30px] max-tablet:tracking-[-1.2px]">
          {page.data.title}
        </h1>
        {page.data.description ? (
          <p className="mt-[13px] text-[16.5px]/[1.55] text-muted max-desktop:mt-2.5 max-desktop:text-[14.5px] max-tablet:text-[13px]">
            {page.data.description}
          </p>
        ) : null}
        {tags.length ? (
          <div className="mt-4.5 flex flex-wrap gap-2">
            {tags.map((tag, index) => (
              <span
                key={tag}
                className={`caps inline-flex h-5.5 items-center rounded-full bg-canvas px-2.5 text-[8.5px] whitespace-nowrap inset-ring inset-ring-line ${index % 2 === 0 ? 'text-cloud' : 'text-violet'}`}
              >
                {tag}
              </span>
            ))}
          </div>
        ) : null}
        <p className="mt-4 border-b border-line pb-5.5 font-mono text-[9.5px]/[1.4] tracking-[0.5px] text-faint uppercase">
          Updated {updated}
          <span className="mx-2">•</span>
          {readTime} min read
        </p>
        <div className="docs-prose">
          <MDX components={docsMdxComponents} />
        </div>
        {prev || next ? (
          <nav
            aria-label="Previous and next pages"
            className="mt-9.5 grid grid-cols-2 gap-4 max-desktop:mt-6.5 max-tablet:grid-cols-1 max-tablet:gap-2"
          >
            {prev ? <PagerCard entry={prev} label="← Previous" /> : <span className="max-desktop:hidden" aria-hidden />}
            {next ? <PagerCard entry={next} label="Next →" /> : <span className="max-desktop:hidden" aria-hidden />}
          </nav>
        ) : null}
      </article>
      <aside className="sticky top-24.5 max-board:hidden">
        <DocsToc items={shownToc} />
      </aside>
    </div>
  );
}
