import type { ReactNode } from 'react';
import type { Role } from '@/lib/fig';
import { ROLE_TEXT } from '@/lib/roles';

/** The page width and the space at its sides. `narrow` is for a page of plain text. */
export function Container({
  as: Tag = 'div',
  narrow = false,
  className,
  children,
}: {
  as?: 'div' | 'article';
  narrow?: boolean;
  className: string;
  children: ReactNode;
}) {
  return (
    <Tag
      className={`mx-auto w-full px-18 max-tablet:px-6 max-[361px]:px-4.5 ${narrow ? 'max-w-190' : 'max-w-360'} ${className}`}
    >
      {children}
    </Tag>
  );
}

/** The small coloured line above a title. */
export function Kicker({ role = 'cloud', className = '', children }: { role?: Role; className?: string; children: ReactNode }) {
  return (
    <p className={`caps text-[10px] max-tablet:text-[11px] max-tablet:tracking-[1.3px] ${ROLE_TEXT[role]} ${className}`}>
      {children}
    </p>
  );
}

/** The text under a title. */
export function Lede({ className, children }: { className: string; children: ReactNode }) {
  return (
    <p className={`text-[16px]/[1.55] text-muted max-tablet:text-[14px] ${className}`}>{children}</p>
  );
}

/** The line, the kicker and the title that open a section. */
export function SectionHead({ id, kicker, wide = false, children }: { id: string; kicker: string; wide?: boolean; children: ReactNode }) {
  return (
    <>
      <div className="h-px bg-line" aria-hidden />
      <Kicker className="max-tablet:mt-7.5">{kicker}</Kicker>
      <h2
        id={id}
        className={`mt-4 text-[42px]/[1.08] font-[650] tracking-[-1.7px] text-ink max-tablet:mt-3.5 max-tablet:text-[26px]/[1.1] max-tablet:tracking-[-1px] ${wide ? 'max-w-250' : 'max-w-225'}`}
      >
        {children}
      </h2>
    </>
  );
}

export const TEXT_LINK = 'text-cloud underline underline-offset-3';

/** One headed part of a page of plain text. */
export function TextSection({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section id={id} aria-labelledby={`${id}-title`} className="mt-11 text-[15px]/[1.65] text-muted">
      <h2 id={`${id}-title`} className="mb-3 text-[21px]/[1.25] font-semibold tracking-[-0.4px] text-ink">
        {title}
      </h2>
      {children}
    </section>
  );
}

/** The title of a page of plain text. */
export function TextTitle({ children }: { children: ReactNode }) {
  return (
    <h1 className="mt-3 text-[60px]/none font-[650] tracking-[-3px] max-tablet:text-[38px] max-tablet:tracking-[-1.9px]">
      {children}
    </h1>
  );
}
