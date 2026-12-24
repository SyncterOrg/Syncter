'use client';

import { useCallback, useEffect, useState, type ReactNode } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { ChevronDown, Menu, Search, X } from 'lucide-react';
import type { DocEntry, DocGroup, DocSet } from '@/lib/source';
import { DocsButton } from './DocsButton';
import { DocsSearch } from './DocsSearch';
import { DocsThemeToggle } from './DocsThemeToggle';

function norm(url: string): string {
  return url.replace(/\/+$/, '') || '/';
}

function Logo() {
  return (
    <span className="docs-logo" aria-label="Syncter home">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo-black.svg" alt="" width={26} height={26} className="logo-light" />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo-white.svg" alt="" width={26} height={26} className="logo-dark" />
      <span className="docs-logo-name">Syncter</span>
    </span>
  );
}

function DocsTree({
  groups,
  onNavigate,
  idPrefix,
}: {
  groups: DocGroup[];
  onNavigate?: () => void;
  idPrefix: string;
}) {
  const pathname = norm(usePathname() || '');
  const [closed, setClosed] = useState<Record<string, boolean>>({});

  return (
    <div className="docs-tree">
      {groups.map((group) => {
        const isClosed = Boolean(closed[group.name]);
        const panelId = `${idPrefix}-group-${group.name.replace(/[^a-z0-9]+/gi, '-').toLowerCase()}`;
        return (
          <div className="docs-tree-group" key={group.name}>
            <button
              type="button"
              className="docs-tree-heading"
              aria-expanded={!isClosed}
              aria-controls={panelId}
              onClick={() => setClosed((state) => ({ ...state, [group.name]: !state[group.name] }))}
            >
              <span>{group.name}</span>
              <ChevronDown
                aria-hidden
                width={14}
                height={14}
                strokeWidth={2}
                className={`docs-tree-chevron${isClosed ? ' is-closed' : ''}`}
              />
            </button>
            <ul className="docs-tree-list" id={panelId} hidden={isClosed}>
              {group.pages.map((page) => {
                const active = norm(page.url) === pathname;
                return (
                  <li key={page.url}>
                    <Link
                      href={page.url}
                      className={`docs-tree-link${active ? ' is-active' : ''}`}
                      aria-current={active ? 'page' : undefined}
                      onClick={onNavigate}
                    >
                      {page.navTitle}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        );
      })}
    </div>
  );
}

export function DocsShell({
  set,
  groups,
  registry,
  children,
}: {
  set: DocSet;
  groups: DocGroup[];
  registry: DocEntry[];
  children: ReactNode;
}) {
  const [searchOpen, setSearchOpen] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [setMenuOpen, setSetMenuOpen] = useState(false);

  const openSearch = useCallback(() => {
    setSearchOpen(true);
    setMobileOpen(false);
    setSetMenuOpen(false);
  }, []);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        setSearchOpen((value) => !value);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  useEffect(() => {
    if (!mobileOpen) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setMobileOpen(false);
    };
    window.addEventListener('keydown', onKey);
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      window.removeEventListener('keydown', onKey);
      document.body.style.overflow = previous;
    };
  }, [mobileOpen]);

  const setLabel = set === 'consumer' ? 'Consumer' : 'Developer';

  return (
    <div className="docs-root">
      <a className="docs-skip" href="#docs-main">
        Skip to content
      </a>

      <header className="docs-topnav" role="banner">
        <div className="docs-topnav-inner">
          <Link href="/" className="docs-topnav-brand" aria-label="Syncter home">
            <Logo />
          </Link>
          <span className="docs-nav-divider" aria-hidden />
          <span className="docs-nav-docs">Docs</span>

          <nav className="docs-space-switch" aria-label="Documentation set">
            <Link
              href="/docs/consumer"
              className={`docs-space-option${set === 'consumer' ? ' is-active' : ''}`}
              aria-current={set === 'consumer' ? 'page' : undefined}
            >
              Consumer
            </Link>
            <Link
              href="/docs/developer"
              className={`docs-space-option${set === 'developer' ? ' is-active' : ''}`}
              aria-current={set === 'developer' ? 'page' : undefined}
            >
              Developer
            </Link>
          </nav>

          <button type="button" className="docs-search-trigger" onClick={openSearch} aria-label="Search docs (Command K)">
            <Search aria-hidden width={15} height={15} strokeWidth={2} />
            <span className="docs-search-trigger-text">Search docs</span>
            <kbd className="docs-search-trigger-kbd">⌘K</kbd>
          </button>

          <div className="docs-topnav-right">
            <DocsThemeToggle />
            <DocsButton />
          </div>
        </div>
      </header>

      <header className="docs-mobilenav" role="banner">
        <button
          type="button"
          className="docs-icon-btn docs-mobile-menu"
          aria-label="Open navigation menu"
          aria-expanded={mobileOpen}
          aria-controls="docs-mobile-sheet"
          onClick={() => setMobileOpen(true)}
        >
          <Menu aria-hidden width={20} height={20} strokeWidth={2} />
        </button>
        <Link href="/" className="docs-mobilenav-brand" aria-label="Syncter home">
          <Logo />
        </Link>
        <div className="docs-mobile-set">
          <button
            type="button"
            className="docs-mobile-set-btn"
            aria-expanded={setMenuOpen}
            aria-haspopup="menu"
            onClick={() => setSetMenuOpen((value) => !value)}
          >
            <span>{setLabel}</span>
            <ChevronDown aria-hidden width={11} height={11} strokeWidth={2.2} />
          </button>
          {setMenuOpen ? (
            <div className="docs-mobile-set-menu" role="menu" aria-label="Documentation set">
              <Link
                href="/docs/consumer"
                role="menuitemradio"
                aria-checked={set === 'consumer'}
                className={set === 'consumer' ? 'is-active' : ''}
                onClick={() => setSetMenuOpen(false)}
              >
                Consumer
              </Link>
              <Link
                href="/docs/developer"
                role="menuitemradio"
                aria-checked={set === 'developer'}
                className={set === 'developer' ? 'is-active' : ''}
                onClick={() => setSetMenuOpen(false)}
              >
                Developer
              </Link>
            </div>
          ) : null}
        </div>
        <button
          type="button"
          className="docs-icon-btn docs-mobile-search"
          aria-label="Search docs"
          onClick={openSearch}
        >
          <Search aria-hidden width={19} height={19} strokeWidth={1.9} />
        </button>
      </header>

      <div className="docs-shell">
        <nav className="docs-sidebar" aria-label="Docs navigation">
          <DocsTree groups={groups} idPrefix="desktop" />
        </nav>
        <main id="docs-main" className="docs-main" tabIndex={-1}>
          {children}
        </main>
      </div>

      {mobileOpen ? (
        <div className="docs-sheet-overlay" onMouseDown={() => setMobileOpen(false)} role="presentation">
          <nav
            id="docs-mobile-sheet"
            className="docs-sheet"
            aria-label="Docs navigation"
            role="dialog"
            aria-modal="true"
            onMouseDown={(event) => event.stopPropagation()}
          >
            <div className="docs-sheet-head">
              <Link href="/" className="docs-mobilenav-brand" aria-label="Syncter home">
                <Logo />
              </Link>
              <button
                type="button"
                className="docs-icon-btn"
                aria-label="Close navigation menu"
                onClick={() => setMobileOpen(false)}
              >
                <X aria-hidden width={20} height={20} strokeWidth={2} />
              </button>
            </div>
            <div className="docs-sheet-body">
              <DocsTree groups={groups} onNavigate={() => setMobileOpen(false)} idPrefix="mobile" />
            </div>
            <div className="docs-sheet-foot">
              <Link
                href="/docs/consumer"
                className={`docs-sheet-set${set === 'consumer' ? ' is-active' : ''}`}
                onClick={() => setMobileOpen(false)}
              >
                Consumer docs
              </Link>
              <Link
                href="/docs/developer"
                className={`docs-sheet-set${set === 'developer' ? ' is-active' : ''}`}
                onClick={() => setMobileOpen(false)}
              >
                Developer docs
              </Link>
              <div className="docs-sheet-theme">
                <span>Theme</span>
                <DocsThemeToggle />
              </div>
            </div>
          </nav>
        </div>
      ) : null}

      {searchOpen ? <DocsSearch onClose={() => setSearchOpen(false)} registry={registry} /> : null}
    </div>
  );
}
