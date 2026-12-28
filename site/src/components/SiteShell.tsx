import type { ReactNode } from 'react';
import { SiteFooter } from './SiteFooter';
import { SiteHeader } from './SiteHeader';

/** The header and the footer around a page. */
export function SiteShell({ children }: { children: ReactNode }) {
  return (
    <div className="aa min-h-screen overflow-x-clip bg-canvas text-ink">
      <SiteHeader />
      <main>{children}</main>
      <SiteFooter />
    </div>
  );
}
