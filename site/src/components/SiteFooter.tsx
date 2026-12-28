import Link from 'next/link';
import { FOOTER_COLS, FOOTER_LINE } from '@/lib/site';
import { LogoMark } from './ThemeImage';

export function SiteFooter() {
  return (
    <footer className="mx-auto max-w-360 bg-canvas px-18 pb-10 max-wide:px-10 max-tablet:px-6">
      <div aria-hidden className="h-px bg-line" />
      <div className="grid grid-cols-[1fr_repeat(4,150px)] gap-x-6 pt-8.5 max-wide:grid-cols-2 max-wide:gap-y-7 max-tablet:gap-x-4 max-tablet:gap-y-6 max-tablet:pt-7">
        <Link
          href="/"
          aria-label="Syncter home"
          className="inline-flex h-fit items-start gap-3.5 text-[20px] font-bold tracking-[-0.4px] text-ink max-wide:col-span-full max-tablet:mb-1 max-tablet:text-[17px] pointer-coarse:min-h-11"
        >
          <LogoMark className="mt-1 size-6.5 max-tablet:size-6" />
          Syncter
        </Link>
        {FOOTER_COLS.map((col) => (
          <div key={col.head}>
            <p className="mb-3.5 font-mono text-[10px] font-semibold tracking-[0.8px] text-ink uppercase">{col.head}</p>
            <ul>
              {col.items.map((item) => (
                <li key={item.label} className="min-h-5.5 text-[10.5px]/5.5 text-muted">
                  {item.href ? (
                    <Link href={item.href} className="hover:text-ink pointer-coarse:inline-flex pointer-coarse:min-h-11 pointer-coarse:items-center">
                      {item.label}
                    </Link>
                  ) : (
                    item.label
                  )}
                </li>
              ))}
            </ul>
          </div>
        ))}
      </div>
      <p className="mt-6.5 max-w-225 text-[9.5px]/[1.5] text-faint max-tablet:mt-6 max-tablet:text-[11px]">{FOOTER_LINE}</p>
    </footer>
  );
}
