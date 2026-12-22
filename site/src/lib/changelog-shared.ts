export const CATEGORIES = ['Releases', 'Privacy', 'Guides', 'Engineering'] as const;
export type ChangelogCategory = (typeof CATEGORIES)[number];

export const CATEGORY_ROLE: Record<ChangelogCategory, 'amber' | 'cloud' | 'teal' | 'violet'> = {
  Releases: 'amber',
  Privacy: 'cloud',
  Guides: 'teal',
  Engineering: 'violet',
};

export type ChangelogEntry = {
  slug: string;
  url: string;
  title: string;
  date: string;
  dateLabel: string;
  category: ChangelogCategory;
  summary: string;
  art?: string;
  role: 'amber' | 'cloud' | 'teal' | 'violet';
  prerelease: boolean;
};

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

export function formatChangelogDate(iso: string): string {
  const [year, month, day] = iso.split('-').map(Number);
  if (!year || !month || !day) return iso;
  return `${MONTHS[month - 1]} ${day}, ${year}`;
}

export function slugFromUrl(url: string): string {
  return url.replace(/^\/changelog\/?/, '').replace(/\/$/, '');
}

export function changelogPath(slug: string): string {
  return `/changelog/${slug}/`;
}
