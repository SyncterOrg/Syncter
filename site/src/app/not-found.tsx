import Link from 'next/link';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { SiteButton } from '@/components/SiteButton';
import { SiteFooter } from '@/components/SiteFooter';
import { SiteHeader } from '@/components/SiteHeader';

export default function NotFound() {
  return (
    <div className="site-shell">
      <SiteHeader />
      <main className="site-main">
        <div className="site-container nf-page">
          <div className="nf-copy">
            <p className="site-kicker site-kicker-cloud">404 · PAGE NOT FOUND</p>
            <h1 className="site-h1 nf-title">This page is not here.</h1>
            <p className="site-lede nf-lede">
              The link may be old, or the page may have moved. Head back to the home page or open the
              documentation.
            </p>
            <div className="nf-actions">
              <SiteButton label="Back to home" href="/" size="md" />
              <SiteButton label="Read the docs" href="/docs/consumer/" kind="secondary" size="md" />
            </div>
            <p className="nf-links">
              Or try the <Link href="/download/">download page</Link>, the{' '}
              <Link href="/security/">security overview</Link>, or the{' '}
              <Link href="/changelog/">changelog</Link>.
            </p>
          </div>
          <div className="nf-artcard sec-glow">
            <DotGlow role="cloud" width={480} height={360} cx={240} cy={180} radius={240} />
            <SiteArt subject="error" className="nf-art" />
          </div>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
