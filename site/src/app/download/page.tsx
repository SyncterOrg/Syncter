import type { Metadata } from 'next';
import { DownloadContent } from './DownloadContent';

export const metadata: Metadata = {
  title: 'Download',
  description:
    'Download Syncter for macOS, Windows, Linux, iOS, Android or the web. Version, system requirements and the bundled syncter CLI.',
  alternates: { canonical: '/download/' },
  openGraph: {
    title: 'Download Syncter',
    description: 'Native apps for macOS, Windows, Linux, iOS and Android, plus the web app.',
    url: '/download/',
    images: [{ url: '/og/download.png', width: 1200, height: 630, alt: 'Download Syncter' }],
  },
  twitter: { card: 'summary_large_image', images: ['/og/download.png'] },
};

export default function DownloadPage() {
  return <DownloadContent />;
}
