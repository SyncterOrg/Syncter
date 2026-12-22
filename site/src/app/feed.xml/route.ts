import { getChangelogEntries } from '@/lib/changelog';
import { SITE_URL, absoluteUrl } from '@/lib/site';

export const dynamic = 'force-static';

function escapeXml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

export async function GET() {
  const entries = await getChangelogEntries();
  const origin = SITE_URL.replace(/\/$/, '');
  const updated = entries[0]?.date ?? '2026-01-01';
  const items = entries
    .map(
      (entry) => `    <item>
      <title>${escapeXml(entry.title)}</title>
      <link>${escapeXml(absoluteUrl(entry.url))}</link>
      <guid isPermaLink="true">${escapeXml(absoluteUrl(entry.url))}</guid>
      <pubDate>${new Date(`${entry.date}T00:00:00Z`).toUTCString()}</pubDate>
      <category>${escapeXml(entry.category)}</category>
      <description>${escapeXml(entry.summary)}</description>
    </item>`,
    )
    .join('\n');
  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>Syncter changelog and blog</title>
    <link>${escapeXml(`${origin}/changelog/`)}</link>
    <description>Release notes and notes from the Syncter team.</description>
    <language>en</language>
    <lastBuildDate>${new Date(`${updated}T00:00:00Z`).toUTCString()}</lastBuildDate>
${items}
  </channel>
</rss>
`;
  return new Response(xml, {
    headers: { 'Content-Type': 'application/rss+xml; charset=utf-8' },
  });
}
