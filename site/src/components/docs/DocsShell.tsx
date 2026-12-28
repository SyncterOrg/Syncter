'use client';

import { useCallback, useEffect, useState, type ReactNode } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { ChevronDown, Menu, Search, X } from 'lucide-react';
import type { DocEntry, DocGroup, DocSet } from '@/lib/source';
import { SiteButton } from '../SiteButton';
import { LogoMark } from '../ThemeImage';
import { DocsSearch } from './DocsSearch';
import { DocsThemeToggle } from './DocsThemeToggle';

function norm(url: string): string {
  return url.replace(/\/+$/, '') || '/';
}

/** The blue line at the left edge of the page you are on. */
const ACTIVE_LINE = 'shadow-[inset_2px_0_0_var(--tone-role-cloud)]';
const ICON_BUTTON =
  'inline-flex size-11 flex-none cursor-pointer items-center justify-center rounded-[10px] hover:bg-raised hover:text-ink';
const HOME = {
  top: 'text-[18px]/none tracking-[-0.4px]',
  small: '-ml-0.5 text-[15.5px]/none tracking-[-0.3px]',
};

function HomeLink({ size }: { size: keyof typeof HOME }) {
  return (
    <Link
      href="/"
      aria-label="Syncter home"
      className={`inline-flex items-center gap-1.5 rounded-lg font-bold text-ink ${HOME[size]}`}
    >
      <LogoMark className={size === 'top' ? 'size-6.5' : 'size-6'} />
      Syncter
    </Link>
  );
}

const SETS: Array<{ key: DocSet; href: string; label: string }> = [
  { key: 'guide', href: '/docs/guide', label: 'Guide' },
  { key: 'developer', href: '/docs/developer', label: 'Developer' },
];

/** `large` is the tree in the menu of a phone. */
function DocsTree({
  groups,
  onNavigate,
  large = false,
}: {
  groups: DocGroup[];
  onNavigate?: () => void;
  large?: boolean;
}) {
  const pathname = norm(usePathname() || '');
  const [closed, setClosed] = useState<Record<string, boolean>>({});

  return (
    <div className={`pr-0.5 ${large ? '' : 'sticky top-22 max-h-[calc(100vh-108px)] overflow-y-auto'}`}>
      {groups.map((group) => {
        const isClosed = Boolean(closed[group.name]);
        const panelId = `${large ? 'mobile' : 'desktop'}-group-${group.name.replace(/[^a-z0-9]+/gi, '-').toLowerCase()}`;
        return (
          <div className={large ? 'not-first:mt-3.5' : 'not-first:mt-3'} key={group.name}>
            <button
              type="button"
              aria-expanded={!isClosed}
              aria-controls={panelId}
              onClick={() => setClosed((state) => ({ ...state, [group.name]: !state[group.name] }))}
              className={`group caps font-sans flex w-full cursor-pointer items-center justify-between rounded-md pr-2.5 text-left leading-[1.5] text-muted ${
                large ? 'min-h-10 text-[10px]' : 'min-h-6.5 text-[9px] pointer-coarse:min-h-11'
              }`}
            >
              <span>{group.name}</span>
              <ChevronDown
                aria-hidden
                width={14}
                height={14}
                strokeWidth={2}
                className={`flex-none transition duration-140 group-hover:opacity-100 group-focus-visible:opacity-100 pointer-coarse:opacity-100 ${isClosed ? '-rotate-90' : 'opacity-0'}`}
              />
            </button>
            <ul id={panelId} hidden={isClosed}>
              {group.pages.map((page) => {
                const active = norm(page.url) === pathname;
                return (
                  <li key={page.url}>
                    <Link
                      href={page.url}
                      aria-current={active ? 'page' : undefined}
                      onClick={onNavigate}
                      className={`flex items-center rounded-lg py-1 pr-2.5 leading-[1.25] ${
                        large ? 'min-h-11 pl-4.5 text-[14px]' : 'min-h-[31px] pl-[15px] text-[12.5px] pointer-coarse:min-h-11'
                      } ${active ? `font-semibold text-ink bg-[color-mix(in_srgb,var(--tone-role-cloud)_9%,var(--tone-canvas))] ${ACTIVE_LINE}` : 'font-medium text-muted hover:text-ink'}`}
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

  return (
    <div className="aa min-h-screen overflow-x-clip bg-canvas text-ink">
      <a
        href="#docs-main"
        className="absolute -top-25 left-4 z-200 rounded-[10px] bg-canvas px-3.5 py-2.5 text-[13px] font-semibold text-ink inset-ring inset-ring-line focus:top-2.5"
      >
        Skip to content
      </a>

      <header className="sticky top-0 z-50 border-b border-line bg-canvas max-desktop:hidden">
        <div className="relative mx-auto flex h-15 max-w-360 items-center pr-15 pl-6 max-board:pr-6">
          <HomeLink size="top" />
          <span aria-hidden className="mr-[13px] ml-3 h-6.5 w-px flex-none bg-line" />
          <span className="text-[13px] font-medium whitespace-nowrap text-muted">Docs</span>

          <nav
            aria-label="Documentation set"
            className="ml-13 inline-flex h-8 flex-none items-center rounded-2xl bg-raised p-[3px] max-board:ml-5"
          >
            {SETS.map(({ key, href, label }) => (
              <Link
                key={key}
                href={href}
                aria-current={set === key ? 'page' : undefined}
                className={`inline-flex h-6.5 w-[115px] items-center justify-center rounded-[13px] text-[12.5px] whitespace-nowrap ${
                  set === key ? 'bg-canvas font-semibold text-ink inset-ring inset-ring-line' : 'font-medium text-muted hover:text-ink'
                }`}
              >
                {label}
              </Link>
            ))}
          </nav>

          <button
            type="button"
            onClick={openSearch}
            aria-label="Search docs (Command K)"
            className="mx-auto flex h-8.5 w-75 min-w-37.5 shrink cursor-pointer items-center gap-[9px] rounded-[10px] border border-line bg-surface pr-[9px] pl-3.5 text-muted hover:border-faint hover:text-ink max-board:w-60 board:ml-58"
          >
            <Search aria-hidden width={15} height={15} strokeWidth={2} />
            <span className="flex-1 truncate text-left text-[12.5px]">Search docs</span>
            <kbd className="inline-flex h-6 w-10.5 flex-none items-center justify-center rounded-md border border-line bg-canvas text-[11px] text-muted">
              ⌘K
            </kbd>
          </button>

          <div className="flex flex-none items-center gap-2.5">
            <DocsThemeToggle className={`text-muted ${ICON_BUTTON}`} />
            <SiteButton size="docs" dots />
          </div>
        </div>
      </header>

      <header className="sticky top-0 z-50 flex h-14 items-center border-b border-line bg-canvas px-1 desktop:hidden">
        <button
          type="button"
          aria-label="Open navigation menu"
          aria-expanded={mobileOpen}
          aria-controls="docs-mobile-sheet"
          onClick={() => setMobileOpen(true)}
          className={`text-ink ${ICON_BUTTON}`}
        >
          <Menu aria-hidden width={20} height={20} strokeWidth={2} />
        </button>
        <HomeLink size="small" />
        <div className="relative ml-7.5">
          <button
            type="button"
            aria-expanded={setMenuOpen}
            aria-haspopup="menu"
            onClick={() => setSetMenuOpen((value) => !value)}
            className="inline-flex min-h-11 cursor-pointer items-center gap-[5px] px-1 text-[12px] font-medium text-muted"
          >
            <span>{set === 'guide' ? 'Guide' : 'Developer'}</span>
            <ChevronDown aria-hidden width={11} height={11} strokeWidth={2.2} className="text-faint" />
          </button>
          {setMenuOpen ? (
            <div
              role="menu"
              aria-label="Documentation set"
              className="absolute top-11.5 -left-2 z-60 flex min-w-37.5 flex-col rounded-xl bg-sheet p-1.5 shadow-float inset-ring inset-ring-line"
            >
              {SETS.map(({ key, href, label }) => (
                <Link
                  key={key}
                  href={href}
                  role="menuitemradio"
                  aria-checked={set === key}
                  onClick={() => setSetMenuOpen(false)}
                  className={`flex min-h-11 items-center rounded-lg px-3 text-[13px] ${set === key ? 'bg-raised font-semibold text-ink' : 'font-medium text-muted'}`}
                >
                  {label}
                </Link>
              ))}
            </div>
          ) : null}
        </div>
        <button type="button" aria-label="Search docs" onClick={openSearch} className={`mr-1.5 ml-auto text-ink ${ICON_BUTTON}`}>
          <Search aria-hidden width={19} height={19} strokeWidth={1.9} />
        </button>
      </header>

      <div className="mx-auto max-w-360 desktop:grid desktop:grid-cols-[300px_minmax(0,1fr)]">
        <nav aria-label="Docs navigation" className="self-stretch border-r border-line pt-7 pr-4 pb-12 pl-7 max-desktop:hidden">
          <DocsTree groups={groups} />
        </nav>
        <main id="docs-main" className="min-w-0 focus:outline-none" tabIndex={-1}>
          {children}
        </main>
      </div>

      {mobileOpen ? (
        <div className="fixed inset-0 z-90 flex bg-scrim" onMouseDown={() => setMobileOpen(false)} role="presentation">
          <nav
            id="docs-mobile-sheet"
            aria-label="Docs navigation"
            role="dialog"
            aria-modal="true"
            onMouseDown={(event) => event.stopPropagation()}
            className="flex h-dvh w-[min(320px,88vw)] flex-col overflow-hidden border-r border-line bg-canvas shadow-float"
          >
            <div className="flex h-14 flex-none items-center justify-between border-b border-line pr-1.5 pl-4">
              <HomeLink size="small" />
              <button
                type="button"
                aria-label="Close navigation menu"
                onClick={() => setMobileOpen(false)}
                className={`text-muted ${ICON_BUTTON}`}
              >
                <X aria-hidden width={20} height={20} strokeWidth={2} />
              </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pt-5 pr-4 pb-6 pl-4.5">
              <DocsTree groups={groups} onNavigate={() => setMobileOpen(false)} large />
            </div>
            <div className="flex flex-none flex-col gap-0.5 border-t border-line px-3 pt-2.5 pb-4.5">
              {SETS.map(({ key, href, label }) => (
                <Link
                  key={key}
                  href={href}
                  onClick={() => setMobileOpen(false)}
                  className={`flex min-h-11 items-center rounded-lg px-2.5 text-[14px] ${set === key ? 'bg-raised font-semibold text-ink' : 'font-medium text-muted'}`}
                >
                  {label}
                  {key === 'developer' ? ' docs' : ''}
                </Link>
              ))}
              <div className="flex min-h-11 items-center justify-between pr-1 pl-2.5 text-[13px] text-muted">
                <span>Theme</span>
                <DocsThemeToggle className={`text-muted ${ICON_BUTTON}`} />
              </div>
            </div>
          </nav>
        </div>
      ) : null}

      {searchOpen ? <DocsSearch onClose={() => setSearchOpen(false)} registry={registry} /> : null}
    </div>
  );
}
