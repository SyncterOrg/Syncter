'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { ChevronRight, Menu as MenuIcon } from 'lucide-react';
import { NAV_LINKS, REPO_URL } from '@/lib/site';
import { Button, Txt, u } from './Tone';

export function MobileMenu() {
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open]);

  return (
    <>
      <button
        type="button"
        aria-label="Open menu"
        aria-expanded={open}
        aria-controls="landing-mobile-menu"
        onClick={() => setOpen(true)}
        className="mobile-menu-button"
        style={{ left: u(342), top: u(26) }}
      >
        <MenuIcon aria-hidden width={u(22)} height={u(22)} strokeWidth={2} />
      </button>
      {open ? (
        <div
          className="mobile-menu-overlay"
          role="dialog"
          aria-modal="true"
          aria-label="Menu"
          id="landing-mobile-menu"
        >
          <button
            type="button"
            aria-label="Close menu"
            className="mobile-menu-scrim"
            onClick={() => setOpen(false)}
          />
          <div className="mobile-menu-sheet">
            <div className="mobile-menu-grabber" />
            <Txt x={24} y={32} size={20} weight={650} tracking={-0.4}>
              Menu
            </Txt>
            {NAV_LINKS.map((item, i) => {
              const style = {
                position: 'absolute' as const,
                left: u(24),
                top: u(76 + i * 52),
                width: u(300),
                fontSize: u(17),
                fontWeight: 600,
                color: 'var(--tone-ink)',
                textDecoration: 'none',
                lineHeight: 1.2,
              };
              return (
                <Link key={item.label} href={item.href} onClick={() => setOpen(false)} style={style}>
                  {item.label}
                  <span
                    style={{
                      position: 'absolute',
                      right: u(4),
                      top: u(1),
                      color: 'var(--tone-faint)',
                      lineHeight: 0,
                    }}
                  >
                    <ChevronRight aria-hidden width={u(16)} height={u(16)} strokeWidth={2} />
                  </span>
                </Link>
              );
            })}
            <Button label="Get early access" href={REPO_URL} x={24} y={300} w={342} h={50} />
          </div>
        </div>
      ) : null}
    </>
  );
}
