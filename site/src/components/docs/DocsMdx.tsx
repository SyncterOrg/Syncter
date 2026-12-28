import type { ComponentProps, ReactNode } from 'react';
import Link from 'next/link';
import { Info, TriangleAlert } from 'lucide-react';
import { docsCodeLabel } from '@/lib/codeLabel';
import { iconGlow } from '@/lib/fig';
import { Diagram } from './Diagram';
import { DocsCodeBlock } from './DocsCodeBlock';
import { PICTURE_FRAME, Tutorial } from './Tutorial';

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
    // The text colour is the role: the icon, the tint and the dots at the left edge all use it.
    <div
      role="note"
      className={`relative my-5 flex items-start gap-1.5 overflow-hidden rounded-[14px] bg-[color-mix(in_srgb,currentColor_7.2%,var(--tone-surface))] pt-3.5 pr-4.5 pb-[15px] pl-2.5 inset-ring inset-ring-line max-desktop:pt-[13px] max-desktop:pr-3.5 max-desktop:pb-3.5 dark:bg-[color-mix(in_srgb,currentColor_12%,var(--tone-surface))] ${isWarning ? 'text-amber' : 'text-cloud'}`}
    >
      <span
        aria-hidden
        className="absolute inset-y-0 left-0 w-22.5 bg-[radial-gradient(circle,currentColor_1.1px,transparent_1.4px)] mask-r-from-0% bg-size-[3px_3px] opacity-35"
      />
      <svg className="relative size-9 flex-none" viewBox="0 0 36 36" aria-hidden focusable="false">
        <path d={ICON_GLOW} fill="currentColor" />
        <Icon x={8} y={8} width={20} height={20} strokeWidth={2} />
      </svg>
      <div className="relative min-w-0 flex-1">
        {title ? <div className="text-[14px]/[1.35] font-semibold text-ink">{title}</div> : null}
        <div className="mt-1 text-[12.5px]/[17px] text-muted [&_a]:text-ink [&_code]:text-[0.9em] [&_p]:mb-1.5 [&_p:last-child]:mb-0">
          {children}
        </div>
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
    <div className="my-5 max-w-full overflow-x-auto">
      <table {...props}>{children}</table>
    </div>
  );
}

/** Numbered steps, each with a picture of the app beside it when there is one. */
function Steps({ children }: { children?: ReactNode }) {
  return <ol className="docs-steps">{children}</ol>;
}

function Step({ title, image, children }: { title: string; image?: string; children?: ReactNode }) {
  return (
    <li
      className={`mt-5 grid items-center gap-7.5 text-[14px]/[1.6] max-tablet:mt-7 max-tablet:grid-cols-1 max-tablet:gap-3.5 ${image ? 'grid-cols-[300px_minmax(0,1fr)]' : ''}`}
    >
      <div className="before:mb-[9px] before:block before:font-mono before:text-[10px] before:tracking-[1.4px] before:text-cloud before:content-[counter(step,decimal-leading-zero)] [&_p:last-child]:mb-0">
        <strong className="mb-2.5 block text-[17px]/[1.35] font-[650] tracking-[-0.3px]">{title}</strong>
        {children}
      </div>
      {image ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={`/screens/step-${image}.webp`}
          alt=""
          width={716}
          height={392}
          loading="lazy"
          decoding="async"
          className={PICTURE_FRAME}
        />
      ) : null}
    </li>
  );
}

export const docsMdxComponents = {
  pre: (props: ComponentProps<'pre'>) => <DocsCodeBlock {...props} label={docsCodeLabel(props.children)} />,
  Callout,
  Steps,
  Step,
  Diagram,
  Tutorial,
  a: MdxLink,
  table: MdxTable,
};
