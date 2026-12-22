'use client';

import type { ReactNode } from 'react';
import { Info, TriangleAlert } from 'lucide-react';

export function Callout({
  kind = 'note',
  title,
  children,
}: {
  kind?: 'note' | 'warning';
  title: string;
  children: ReactNode;
}) {
  const warning = kind === 'warning';
  return (
    <aside className={`cl-callout cl-callout-${warning ? 'warning' : 'note'}`}>
      <p className="site-cap cl-callout-kind">
        {warning ? (
          <TriangleAlert aria-hidden width={13} height={13} strokeWidth={2} />
        ) : (
          <Info aria-hidden width={13} height={13} strokeWidth={2} />
        )}
        {kind}
      </p>
      <p className="cl-callout-title">{title}</p>
      <div className="cl-callout-body">{children}</div>
    </aside>
  );
}
