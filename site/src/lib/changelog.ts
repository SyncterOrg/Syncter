import fs from 'node:fs';
import path from 'node:path';
import { defineDocs } from 'fumadocs-mdx/macro';
import { loader } from 'fumadocs-core/source';
import { pageSchema } from 'fumadocs-core/source/schema';
import { z } from 'zod';
import {
  CATEGORIES,
  CATEGORY_ROLE,
  changelogPath,
  formatChangelogDate,
  slugFromUrl,
  type ChangelogCategory,
  type ChangelogEntry,
} from './changelog-shared';

export {
  CATEGORIES,
  CATEGORY_ROLE,
  changelogPath,
  formatChangelogDate,
  slugFromUrl,
  type ChangelogCategory,
  type ChangelogEntry,
} from './changelog-shared';

const changelogSchema = pageSchema.extend({
  date: z.string(),
  category: z.enum(CATEGORIES),
  summary: z.string(),
  art: z.string().optional(),
});

export const changelogDocs = defineDocs({
  dir: 'content/changelog',
  docs: { schema: changelogSchema },
});

export const changelogSource = loader({
  baseUrl: '/changelog',
  source: changelogDocs.toFumadocsSource(),
});

type ChangelogData = {
  title?: string;
  summary?: string;
  date?: string;
  category?: ChangelogCategory;
  art?: string;
  body?: unknown;
  toc?: Array<{ depth: number; url: string; title: unknown }>;
};

export async function loadChangelogData(page: (typeof changelogSource)['getPages'] extends () => Array<infer P> ? P : never): Promise<ChangelogData> {
  const holder = page as unknown as {
    data: ChangelogData & { load: () => Promise<unknown> };
  };
  const head: ChangelogData = {
    title: holder.data.title,
    summary: holder.data.summary,
    date: holder.data.date,
    category: holder.data.category,
    art: holder.data.art,
  };
  const loaded = (await holder.data.load()) as ChangelogData;
  return { ...loaded, ...head };
}

export async function getChangelogEntries(): Promise<ChangelogEntry[]> {
  const entries = await Promise.all(
    changelogSource.getPages().map(async (page) => {
      const data = await loadChangelogData(page);
      const slug = slugFromUrl(page.url);
      const category = (data.category ?? 'Engineering') as ChangelogCategory;
      return {
        slug,
        url: changelogPath(slug),
        title: data.title ?? slug,
        date: data.date ?? '1970-01-01',
        dateLabel: formatChangelogDate(data.date ?? '1970-01-01'),
        category,
        summary: data.summary ?? '',
        art: data.art,
        role: CATEGORY_ROLE[category],
        prerelease: category === 'Releases',
      } satisfies ChangelogEntry;
    }),
  );
  return entries.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : a.title.localeCompare(b.title)));
}

export function readingTimeMinutes(slug: string): number {
  try {
    const raw = fs.readFileSync(path.join(process.cwd(), 'content', 'changelog', `${slug}.mdx`), 'utf8');
    const body = raw.replace(/^---[\s\S]*?---\s*/, '');
    const plain = body
      .replace(/```[\s\S]*?```/g, ' ')
      .replace(/<[^>]+>/g, ' ')
      .replace(/`[^`]*`/g, ' ')
      .replace(/[#>*_\-|[\]():]/g, ' ');
    const words = plain.trim().split(/\s+/).filter(Boolean).length;
    return Math.max(1, Math.round(words / 200));
  } catch {
    return 1;
  }
}
