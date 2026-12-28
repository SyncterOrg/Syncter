import { defineDocs } from 'fumadocs-mdx/macro';
import { loader } from 'fumadocs-core/source';
import type { AdvancedIndex } from 'fumadocs-core/search/server';
import guideMeta from '../../content/guide/meta.json';
import developerMeta from '../../content/developer/meta.json';

export const guideDocs = defineDocs({
  dir: 'content/guide',
});

export const developerDocs = defineDocs({
  dir: 'content/developer',
});

export const guideSource = loader({
  baseUrl: '/docs/guide',
  source: guideDocs.toFumadocsSource(),
});

export const developerSource = loader({
  baseUrl: '/docs/developer',
  source: developerDocs.toFumadocsSource(),
});

type Source = typeof guideSource;

/**
 * One virtual loader over both Collections so search covers the Guide and
 * Developer docs in a single static index.
 */
export const combinedSource = {
  ...guideSource,
  getPages: () => [
    ...guideSource.getPages().map((p) => ({ ...p, data: { ...p.data } })),
    ...developerSource.getPages(),
  ],
  getPageTree: () => ({
    name: 'Docs',
    children: [
      { type: 'folder' as const, name: 'Guide', children: guideSource.getPageTree().children },
      { type: 'folder' as const, name: 'Developer', children: developerSource.getPageTree().children },
    ],
  }),
} as unknown as Source;

export type DocSet = 'guide' | 'developer';

export interface DocEntry {
  set: DocSet;
  slug: string;
  url: string;
  title: string;
  navTitle: string;
  description: string;
  group: string;
}

export interface DocGroup {
  name: string;
  pages: DocEntry[];
}

/** Sidebar label overrides for titles that are too long for the rail. */
const NAV_TITLES: Record<string, string> = {
  'password-passkey-recovery-code': 'Password & recovery code',
};

/** Role tags shown beside the lede on Developer pages. */
export const DOC_TAGS: Record<string, string[]> = {
  'self-hosting': ['Go', 'SQLite', 'JWT auth', 'Docker Compose'],
};

function metaPages(meta: unknown): string[] {
  const raw = (meta as { pages?: unknown[] }).pages ?? [];
  return raw.filter((item): item is string => typeof item === 'string');
}

function slugFromUrl(baseUrl: string, url: string): string {
  if (url === baseUrl || url === `${baseUrl}/`) return 'index';
  const rest = url.startsWith(`${baseUrl}/`) ? url.slice(baseUrl.length + 1) : url;
  return rest.replace(/\/$/, '');
}

export function docGroups(set: DocSet): DocGroup[] {
  const source = set === 'guide' ? guideSource : developerSource;
  const base = `/docs/${set}`;
  const pages = new Map<string, { title: string; description: string }>();
  for (const page of source.getPages()) {
    pages.set(slugFromUrl(base, page.url), {
      title: page.data.title ?? slugFromUrl(base, page.url),
      description: page.data.description ?? '',
    });
  }
  const meta = set === 'guide' ? guideMeta : developerMeta;
  const groups: DocGroup[] = [];
  let current: DocGroup | null = null;
  for (const item of metaPages(meta)) {
    if (item.startsWith('---') && item.endsWith('---')) {
      current = { name: item.slice(3, -3), pages: [] };
      groups.push(current);
      continue;
    }
    const info = pages.get(item);
    if (!info) continue;
    if (!current) {
      current = { name: 'Docs', pages: [] };
      groups.push(current);
    }
    current.pages.push({
      set,
      slug: item,
      url: item === 'index' ? base : `${base}/${item}`,
      title: info.title,
      navTitle: NAV_TITLES[item] ?? info.title,
      description: info.description,
      group: current.name,
    });
  }
  return groups.filter((group) => group.pages.length > 0);
}

export function docEntries(set: DocSet): DocEntry[] {
  return docGroups(set).flatMap((group) => group.pages);
}

export function allDocEntries(): DocEntry[] {
  return [...docEntries('guide'), ...docEntries('developer')];
}

export function normalizeUrl(url: string): string {
  return url.replace(/\/+$/, '') || '/';
}

export function findDocEntry(set: DocSet, url: string): DocEntry | undefined {
  const target = normalizeUrl(url);
  return docEntries(set).find((entry) => normalizeUrl(entry.url) === target);
}

export function pageSet(url: string): 'guide' | 'developer' {
  return url.startsWith('/docs/developer') ? 'developer' : 'guide';
}

export async function buildSearchIndex(
  page: ReturnType<Source['getPages']>[number],
): Promise<AdvancedIndex> {
  const set = pageSet(page.url);
  const structuredData =
    typeof page.data.structuredData === 'function'
      ? await page.data.structuredData()
      : await page.data.structuredData;
  return {
    id: page.url,
    title: page.data.title ?? '',
    description: page.data.description,
    url: page.url,
    breadcrumbs: [set === 'guide' ? 'Guide' : 'Developer'],
    tag: set,
    structuredData,
  };
}

