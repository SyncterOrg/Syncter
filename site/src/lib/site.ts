/** One place for the public origin, outbound links and shared site chrome. */
export const SITE_URL = process.env.NEXT_PUBLIC_SITE_URL || 'https://syncter.com';

export const REPO_URL = 'https://github.com/SyncterOrg/Syncter';

/** Who is behind Syncter. The stores show the same name. */
export const LEGAL_NAME = 'Akshay Kalathil';

export const CONTACT_PRIVACY = 'privacy@syncter.com';

/** For everything else, and for reports of abuse. */
export const CONTACT_HELLO = 'hello@syncter.com';

/** The web app, for a person without the app. */
export const WEB_APP_URL = 'https://api.syncter.com/';

/** Where "Get early access" goes. Use REPO_URL once the repository is public. */
export const EARLY_ACCESS_URL = `mailto:${CONTACT_HELLO}?subject=Early%20access%20to%20Syncter`;

export const NAV_LINKS = [
  { label: 'Product', href: '/#restore' },
  { label: 'Storage', href: '/#storage' },
  { label: 'Security', href: '/security/' },
  { label: 'Docs', href: '/docs/guide/' },
] as const;

export type FooterLink = { label: string; href?: string };

export const FOOTER_COLS: Array<{ head: string; items: FooterLink[] }> = [
  {
    head: 'Product',
    items: [
      { label: 'Backup', href: '/docs/guide/set-up-a-backup/' },
      { label: 'Recover', href: '/docs/guide/recover-files/' },
      { label: 'Versions', href: '/docs/guide/versions/' },
      { label: 'Folder sync', href: '/docs/guide/sync-folders/' },
    ],
  },
  {
    head: 'Storage',
    items: [
      { label: 'Google Drive', href: '/docs/guide/set-up-a-backup/' },
      { label: 'OneDrive', href: '/docs/guide/set-up-a-backup/' },
      { label: 'Dropbox', href: '/docs/guide/set-up-a-backup/' },
      { label: 'S3 / B2 / R2', href: '/docs/guide/set-up-a-backup/' },
    ],
  },
  {
    head: 'Security',
    items: [
      { label: 'Encryption', href: '/security/#encryption' },
      { label: 'Cloud Recovery', href: '/docs/guide/cloud-recovery/' },
      { label: 'Privacy policy', href: '/privacy/' },
      { label: 'Terms of use', href: '/terms/' },
      { label: 'Delete account', href: '/delete-account/' },
    ],
  },
  {
    head: 'More',
    items: [
      { label: 'Docs', href: '/docs/guide/' },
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
