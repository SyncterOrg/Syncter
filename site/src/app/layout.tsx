import type { Metadata } from 'next';
import type { ReactNode } from 'react';
import localFont from 'next/font/local';
import { RootProvider } from 'fumadocs-ui/provider/next';
import { ROLE } from '@/lib/fig';
import { SITE_URL } from '@/lib/site';
import './globals.css';

const inter = localFont({
  src: [{ path: '../fonts/InterVariable.woff2', weight: '100 900', style: 'normal' }],
  variable: '--font-inter',
  display: 'swap',
});

const jetbrains = localFont({
  src: [{ path: '../fonts/JetBrainsMono-Regular.ttf', weight: '400', style: 'normal' }],
  variable: '--font-jetbrains',
  display: 'swap',
});

export const metadata: Metadata = {
  metadataBase: new URL(SITE_URL),
  title: {
    default: 'Syncter — Back up what matters. Keep it yours.',
    template: '%s — Syncter',
  },
  description:
    'Syncter is an encrypted backup client for the storage you already trust. Recover a version on native desktop and mobile; web recovery is browser-safe.',
  icons: { icon: '/favicon.svg' },
  openGraph: {
    type: 'website',
    siteName: 'Syncter',
    images: [{ url: '/og/home.png', width: 1200, height: 630, alt: 'Syncter — Back up what matters. Keep it yours.' }],
  },
  twitter: {
    card: 'summary_large_image',
    images: ['/og/home.png'],
  },
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning className={`${inter.variable} ${jetbrains.variable}`}>
      <head>
        <link rel="alternate" type="application/rss+xml" title="Syncter changelog and blog" href="/feed.xml" />
      </head>
      <body>
        <a className="skip-link" href="#main-content">
          Skip to content
        </a>
        <svg width="0" height="0" style={{ position: 'absolute' }} aria-hidden>
          <defs>
            {(Object.keys(ROLE) as Array<keyof typeof ROLE>).map((role) => (
              <linearGradient key={role} id={`tone-grad-${role}`} x1="0" y1="0" x2="1" y2="1">
                <stop offset="0" stopColor={`var(--role-${role}-1)`} />
                <stop offset="1" stopColor={`var(--role-${role}-2)`} />
              </linearGradient>
            ))}
          </defs>
        </svg>
        <RootProvider
          theme={{ defaultTheme: 'system', enableSystem: true, attribute: 'class' }}
          search={{
            options: {
              type: 'static',
              api: '/api/search',
              tags: [
                { name: 'Consumer', value: 'consumer' },
                { name: 'Developer', value: 'developer' },
              ],
              allowClear: true,
            },
          }}
        >
          <div id="main-content" tabIndex={-1}>
            {children}
          </div>
        </RootProvider>
      </body>
    </html>
  );
}
