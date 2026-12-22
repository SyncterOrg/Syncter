/** One place for the public origin, outbound links and shared site chrome. */
export const SITE_URL = process.env.NEXT_PUBLIC_SITE_URL || 'https://syncter.com';

export const REPO_URL = 'https://github.com/SyncterOrg/Syncter';

export const NAV_LINKS = [
  { label: 'Product', href: '/#restore' },
  { label: 'Storage', href: '/#storage' },
  { label: 'Security', href: '/security/' },
  { label: 'Docs', href: '/docs/consumer/' },
] as const;

export type FooterLink = { label: string; href?: string };

export const FOOTER_COLS: Array<{ head: string; items: FooterLink[] }> = [
  {
    head: 'Product',
    items: [
      { label: 'Backup', href: '/docs/consumer/set-up-a-backup/' },
      { label: 'Recover', href: '/docs/consumer/recover-files/' },
      { label: 'Versions', href: '/docs/consumer/versions/' },
      { label: 'Folder sync', href: '/docs/consumer/sync-folders/' },
    ],
  },
  {
    head: 'Storage',
    items: [
      { label: 'Google Drive', href: '/docs/consumer/set-up-a-backup/' },
      { label: 'OneDrive', href: '/docs/consumer/set-up-a-backup/' },
      { label: 'Dropbox', href: '/docs/consumer/set-up-a-backup/' },
      { label: 'S3 / B2 / R2', href: '/docs/consumer/set-up-a-backup/' },
    ],
  },
  {
    head: 'Security',
    items: [
      { label: 'Encryption', href: '/security/#encryption' },
      { label: 'Cloud Recovery', href: '/docs/consumer/cloud-recovery/' },
      { label: 'Privacy', href: '/security/#privacy' },
    ],
  },
  {
    head: 'More',
    items: [
      { label: 'Docs', href: '/docs/consumer/' },
      { label: 'Download', href: '/download/' },
      { label: 'Changelog', href: '/changelog/' },
      { label: 'Status' },
    ],
  },
];

export const FOOTER_LINE = '© 2026 Syncter.';

export function absoluteUrl(path: string): string {
  if (/^https?:\/\//.test(path)) return path;
  return `${SITE_URL.replace(/\/$/, '')}${path.startsWith('/') ? path : `/${path}`}`;
}
