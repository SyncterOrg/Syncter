'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { ChevronRight, Menu as MenuIcon } from 'lucide-react';
import { NAV_LINKS } from '@/lib/site';
import { SiteButton } from './SiteButton';
import { LogoMark } from './ThemeImage';

/** `dots` draws the button as on the home page. */
export function SiteHeader({ dots = false }: { dots?: boolean }) {
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    window.addEventListener('keydown', onKey);
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      window.removeEventListener('keydown', onKey);
      document.body.style.overflow = previous;
    };
  }, [open]);

  return (
    <header className="relative z-30">
      <div className="relative mx-auto flex h-24 max-w-360 items-center px-18 max-wide:h-22 max-wide:px-10 max-tablet:h-18 max-tablet:px-6">
        <Link
          href="/"
          aria-label="Syncter home"
          className="inline-flex items-center gap-2.5 text-[20px] font-bold tracking-[-0.4px] text-ink max-tablet:gap-2 max-tablet:text-[18px] pointer-coarse:min-h-11"
        >
          <LogoMark className="size-7.5 max-tablet:size-6.5" />
          Syncter
        </Link>
        <nav
          aria-label="Primary"
          className="absolute top-0 left-140 flex h-24 items-center max-wide:static max-wide:ml-auto max-wide:h-auto max-laptop:hidden"
        >
          {NAV_LINKS.map((item) => (
            <Link
              key={item.label}
              href={item.href}
              className="inline-flex h-24 w-25 items-center text-[14px] text-muted hover:text-ink max-wide:h-11 max-wide:w-auto max-wide:px-3"
            >
              {item.label}
            </Link>
          ))}
        </nav>
        <div className="absolute top-6.5 right-18 max-wide:static max-wide:ml-5 max-laptop:hidden">
          <SiteButton size="nav" dots={dots} />
        </div>
        <button
          type="button"
          aria-label="Open menu"
          aria-expanded={open}
          aria-controls="site-menu"
          onClick={() => setOpen(true)}
          className="absolute top-5.5 right-6 inline-flex size-11 cursor-pointer items-center justify-center rounded-[10px] text-ink laptop:hidden max-tablet:top-3.5 max-tablet:right-3.5"
        >
          <MenuIcon aria-hidden width={22} height={22} strokeWidth={2} />
        </button>
      </div>
      {open ? (
        <div className="fixed inset-0 z-100" role="dialog" aria-modal="true" aria-label="Menu">
          <button
            type="button"
            aria-label="Close menu"
            onClick={() => setOpen(false)}
            className="absolute inset-0 size-full cursor-pointer bg-scrim"
          />
          <div
            id="site-menu"
            className="absolute bottom-0 left-1/2 h-95 w-[min(100%,390px)] -translate-x-1/2 overflow-hidden rounded-t-[28px] bg-sheet px-6 pt-7.5 pb-6 shadow-float inset-ring inset-ring-line"
          >
            <div aria-hidden className="absolute top-2 left-[calc(50%-18px)] h-[5px] w-9 rounded-full bg-faint" />
            <p className="mt-3 mb-4.5 text-[20px] font-[650] tracking-[-0.4px]">Menu</p>
            <nav className="flex flex-col" aria-label="Menu">
              {NAV_LINKS.map((item) => (
                <Link
                  key={item.label}
                  href={item.href}
                  onClick={() => setOpen(false)}
                  className="flex min-h-13 items-center justify-between text-[17px] font-semibold text-ink"
                >
                  {item.label}
                  <ChevronRight aria-hidden width={16} height={16} strokeWidth={2} className="text-faint" />
                </Link>
              ))}
            </nav>
            <SiteButton size="lg" className="mt-3 w-full" />
          </div>
        </div>
      ) : null}
    </header>
  );
}
