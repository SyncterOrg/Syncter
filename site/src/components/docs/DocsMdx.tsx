import type { ReactNode } from 'react';
import Link from 'next/link';
import { Info, TriangleAlert } from 'lucide-react';
import { iconGlow } from '@/lib/fig';
import { DocsCodeBlock } from './DocsCodeBlock';

const ICON_GLOW = iconGlow(20);

function Callout({
  kind = 'note',
  title,
  children,
}: {
  kind?: 'note' | 'warning';
  title?: ReactNode;
  children?: ReactNode;
}) {
  const isWarning = kind === 'warning';
  const Icon = isWarning ? TriangleAlert : Info;
  return (
    <div className={`docs-callout docs-callout-${isWarning ? 'warning' : 'note'}`} role="note">
      <svg className="docs-callout-icon" viewBox="0 0 36 36" aria-hidden focusable="false">
        <path d={ICON_GLOW} fill="currentColor" />
        <Icon x={8} y={8} width={20} height={20} strokeWidth={2} />
      </svg>
      <div className="docs-callout-content">
        {title ? <div className="docs-callout-title">{title}</div> : null}
        <div className="docs-callout-body">{children}</div>
      </div>
    </div>
  );
}

function MdxLink({ href = '', children, ...props }: { href?: string; children?: ReactNode }) {
  if (href.startsWith('/')) {
    return (
      <Link href={href} {...props}>
        {children}
      </Link>
    );
  }
  const external = /^https?:\/\//.test(href);
  return (
    <a href={href} {...props} {...(external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}>
      {children}
    </a>
  );
}

function MdxTable({ children, ...props }: { children?: ReactNode } & React.TableHTMLAttributes<HTMLTableElement>) {
  return (
    <div className="docs-table-wrap">
      <table {...props}>{children}</table>
    </div>
  );
}

export const docsMdxComponents = {
  pre: DocsCodeBlock,
  Callout,
  a: MdxLink,
  table: MdxTable,
};
