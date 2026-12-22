'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { ChevronRight, Menu as MenuIcon } from 'lucide-react';
import { NAV_LINKS } from '@/lib/site';
import { SiteButton } from './SiteButton';

export function SiteHeader() {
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
    <header className="site-header">
      <div className="site-header-inner">
        <Link href="/" className="site-brand" aria-label="Syncter home">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo-black.svg" alt="" aria-hidden className="logo-light site-brand-mark" />
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo-white.svg" alt="" aria-hidden className="logo-dark site-brand-mark" />
          <span className="site-brand-word">Syncter</span>
        </Link>
        <nav className="site-nav" aria-label="Primary">
          {NAV_LINKS.map((item) => (
            <Link key={item.label} href={item.href} className="site-nav-link">
              {item.label}
            </Link>
          ))}
        </nav>
        <div className="site-header-cta">
          <SiteButton size="nav" />
        </div>
        <button
          type="button"
          className="site-menu-button"
          aria-label="Open menu"
          aria-expanded={open}
          aria-controls="site-menu-sheet"
          onClick={() => setOpen(true)}
        >
          <MenuIcon aria-hidden width={22} height={22} strokeWidth={2} />
        </button>
      </div>
      {open ? (
        <div className="site-menu-overlay" role="dialog" aria-modal="true" aria-label="Menu">
          <button
            type="button"
            className="site-menu-scrim"
            aria-label="Close menu"
            onClick={() => setOpen(false)}
          />
          <div className="site-menu-sheet" id="site-menu-sheet">
            <div className="site-menu-grabber" aria-hidden />
            <p className="site-menu-title">Menu</p>
            <nav className="site-menu-links" aria-label="Menu">
              {NAV_LINKS.map((item) => (
                <Link
                  key={item.label}
                  href={item.href}
                  className="site-menu-link"
                  onClick={() => setOpen(false)}
                >
                  {item.label}
                  <ChevronRight aria-hidden width={16} height={16} strokeWidth={2} />
                </Link>
              ))}
            </nav>
            <div className="site-menu-cta">
              <SiteButton label="Get early access" size="lg" />
            </div>
          </div>
        </div>
      ) : null}
    </header>
  );
}
