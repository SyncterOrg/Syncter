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
  const Icon = warning ? TriangleAlert : Info;
  return (
    <aside
      className={`panel relative mt-4 rounded-xl pt-4 pr-4.5 pb-4.5 pl-[21px] before:absolute before:inset-y-0 before:left-0 before:w-[3px] before:rounded-l-xl max-tablet:pt-3.5 max-tablet:pr-4 max-tablet:pb-4 max-tablet:pl-[19px] ${warning ? 'before:bg-amber' : 'before:bg-cloud'}`}
    >
      <p
        className={`caps flex items-center gap-1.5 text-[9px]/[1.5] tracking-[1.2px] max-tablet:text-[10px] ${warning ? 'text-amber' : 'text-cloud'}`}
      >
        <Icon aria-hidden width={13} height={13} strokeWidth={2} />
        {kind}
      </p>
      <p className="mt-2.5 text-[13.5px] font-semibold text-ink max-tablet:text-[14px]">{title}</p>
      <div className="mt-1.5 text-[12.5px]/[1.5] text-muted max-tablet:text-[13px] [&_p]:mt-0">{children}</div>
    </aside>
  );
}
