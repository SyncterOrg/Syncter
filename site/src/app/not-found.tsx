import Link from 'next/link';
import { DotGlow } from '@/components/DotGlow';
import { SiteArt } from '@/components/SiteArt';
import { SiteButton } from '@/components/SiteButton';
import { Container, Kicker, Lede } from '@/components/SiteParts';
import { SiteShell } from '@/components/SiteShell';

const LINK = 'text-device underline underline-offset-3';

export default function NotFound() {
  return (
    <SiteShell>
      <Container className="grid grid-cols-[minmax(0,1fr)_480px] items-center gap-20 pt-18 pb-24 max-desktop:grid-cols-[minmax(0,1fr)_380px] max-desktop:gap-10 max-laptop:grid-cols-1 max-tablet:gap-8 max-tablet:pt-8 max-tablet:pb-16">
        <div>
          <Kicker>404 · Page not found</Kicker>
          <h1 className="mt-3 text-[56px]/[1.06] font-[650] tracking-[-2.6px] max-tablet:text-[38px] max-tablet:tracking-[-1.8px]">
            This page is not here.
          </h1>
          <Lede className="mt-5 max-w-130">
            The link may be old, or the page may have moved. Head back to the home page or open the
            documentation.
          </Lede>
          <div className="mt-7.5 flex flex-wrap gap-3.5">
            <SiteButton label="Back to home" href="/" className="max-tablet:flex-auto" />
            <SiteButton label="Read the docs" href="/docs/guide/" kind="secondary" className="max-tablet:flex-auto" />
          </div>
          <p className="mt-6 text-[14px]/[1.6] text-muted">
            Or try the <Link href="/download/" className={LINK}>download page</Link>, the{' '}
            <Link href="/security/" className={LINK}>security overview</Link>, or the{' '}
            <Link href="/changelog/" className={LINK}>changelog</Link>.
          </p>
        </div>
        <div className="panel relative isolate flex items-center justify-center overflow-hidden p-10 max-laptop:max-w-120">
          <DotGlow role="cloud" width={480} cx={240} cy={180} radius={240} />
          <SiteArt subject="error" className="w-80 max-tablet:w-55" />
        </div>
      </Container>
    </SiteShell>
  );
}
