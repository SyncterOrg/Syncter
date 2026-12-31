import type { MetadataRoute } from 'next';
import { getChangelogEntries } from '@/lib/changelog';
import { SITE_URL, absoluteUrl } from '@/lib/site';
import { allDocEntries } from '@/lib/source';

export const dynamic = 'force-static';

export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const entries = await getChangelogEntries();
  const pages: Array<{ path: string; priority: number }> = [
    { path: '/', priority: 1 },
    { path: '/download/', priority: 0.9 },
    { path: '/security/', priority: 0.9 },
    { path: '/changelog/', priority: 0.8 },
    { path: '/privacy/', priority: 0.3 },
    { path: '/terms/', priority: 0.3 },
    { path: '/delete-account/', priority: 0.3 },
    ...entries.map((entry) => ({ path: entry.url, priority: 0.6 })),
    ...allDocEntries().map((entry) => ({
      path: entry.url.endsWith('/') ? entry.url : `${entry.url}/`,
      priority: 0.5,
    })),
  ];

  const seen = new Set<string>();
  return pages
    .filter((page) => {
      if (seen.has(page.path)) return false;
      seen.add(page.path);
      return true;
    })
    .map((page) => ({
      url: page.path === '/' ? `${SITE_URL.replace(/\/$/, '')}/` : absoluteUrl(page.path),
      changeFrequency: page.path === '/' ? 'weekly' : 'monthly',
      priority: page.priority,
    }));
}
