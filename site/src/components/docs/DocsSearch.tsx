'use client';

import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useStaticSearch } from 'fumadocs-core/search/client/orama-static';
import {
  CornerDownLeft,
  Database,
  FileText,
  FolderSync,
  KeyRound,
  LayoutGrid,
  RotateCcw,
  Search,
  Server,
  Settings,
  Share2,
  Shield,
  Terminal,
  type LucideIcon,
} from 'lucide-react';
import type { DocEntry, DocSet } from '@/lib/source';

interface Row {
  key: string;
  url: string;
  title: string;
  subtitle: string;
  set: DocSet;
  icon: LucideIcon;
}

interface ResultGroup {
  set: DocSet;
  title: string;
  rows: Row[];
}

const SET_TITLE: Record<DocSet, string> = {
  guide: 'Guide',
  developer: 'Developer docs',
};

function normalize(url: string): string {
  return url.replace(/\/+$/, '') || '/';
}

function iconFor(entry: DocEntry): LucideIcon {
  switch (entry.slug) {
    case 'recover-files':
      return FileText;
    case 'versions':
      return RotateCcw;
    case 'password-passkey-recovery-code':
      return KeyRound;
    case 'cloud-recovery':
      return Shield;
    case 'sync-folders':
      return FolderSync;
    case 'share-a-file':
      return Share2;
    case 'settings':
      return Settings;
    case 'cli':
      return Terminal;
    case 'self-hosting':
      return Server;
    case 'ffi-and-bridge':
      return Database;
    case 'architecture':
      return LayoutGrid;
    default:
      return entry.set === 'developer' ? Server : FileText;
  }
}

const Hint = ({ children }: { children: ReactNode }) => <p className="px-3.5 py-7 text-[13px] text-muted">{children}</p>;

const Key = ({ name, children }: { name: string; children: ReactNode }) => (
  <span className="mr-11 inline-flex items-center gap-2 text-[11.5px] whitespace-nowrap text-muted max-desktop:mr-2.5 max-desktop:gap-[5px] max-desktop:text-[10.5px]">
    <kbd className="inline-flex h-5 min-w-7.5 items-center justify-center rounded-[5px] border border-line bg-canvas px-1 text-[9.5px] max-desktop:min-w-6.5 max-desktop:text-[9px]">
      {name}
    </kbd>
    {children}
  </span>
);

export function DocsSearch({
  onClose,
  registry,
}: {
  onClose: () => void;
  registry: DocEntry[];
}) {
  const router = useRouter();
  const { search: query, onSearchChange, isLoading, data, error } = useStaticSearch({ from: '/api/search' });
  const [active, setActive] = useState(0);
  const listRef = useRef<HTMLDivElement>(null);
  const index = useMemo(() => new Map(registry.map((entry) => [normalize(entry.url), entry])), [registry]);

  const rows = useMemo<Row[]>(() => {
    if (error || !data) return [];
    const mapped: Row[] = [];
    const seen = new Set<string>();
    for (const raw of data.items.flatMap((item) => (item.type === 'table' ? item.rows : [item]))) {
      const base = normalize(raw.url.split('#')[0]);
      const entry = index.get(base);
      if (!entry) continue;
      const isHeading = raw.type === 'heading';
      const title = isHeading ? raw.content.trim() : entry.title;
      if (!title) continue;
      const key = `${base}|${title}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const subtitle = isHeading
        ? `${entry.group} · ${entry.title}`
        : entry.description
          ? `${entry.group} · ${entry.description}`
          : entry.group;
      mapped.push({
        key,
        url: raw.url.startsWith('/') ? raw.url : `/${raw.url}`,
        title,
        subtitle,
        set: entry.set,
        icon: iconFor(entry),
      });
    }
    return mapped;
  }, [data, error, index]);

  const groups = useMemo<ResultGroup[]>(() => {
    const guide = rows.filter((row) => row.set === 'guide').slice(0, 5);
    const developer = rows.filter((row) => row.set === 'developer').slice(0, 5);
    const out: ResultGroup[] = [];
    if (guide.length) out.push({ set: 'guide', title: SET_TITLE.guide, rows: guide });
    if (developer.length) out.push({ set: 'developer', title: SET_TITLE.developer, rows: developer });
    return out;
  }, [rows]);

  const flat = useMemo(() => groups.flatMap((group) => group.rows), [groups]);

  const go = useCallback(
    (url: string) => {
      onClose();
      router.push(url);
    },
    [onClose, router],
  );

  const onKeyDown = useCallback(
    (event: React.KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault();
        onClose();
        return;
      }
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        if (flat.length) setActive((value) => (value + 1) % flat.length);
        return;
      }
      if (event.key === 'ArrowUp') {
        event.preventDefault();
        if (flat.length) setActive((value) => (value - 1 + flat.length) % flat.length);
        return;
      }
      if (event.key === 'Enter' && flat[active]) {
        event.preventDefault();
        go(flat[active].url);
      }
    },
    [active, flat, go, onClose],
  );

  useEffect(() => {
    const onWindowKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault();
        onClose();
      }
    };
    window.addEventListener('keydown', onWindowKey);
    return () => window.removeEventListener('keydown', onWindowKey);
  }, [onClose]);

  useEffect(() => {
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.body.style.overflow = previous;
    };
  }, []);

  useEffect(() => {
    if (!listRef.current) return;
    const current = listRef.current.querySelector<HTMLElement>('[data-active="true"]');
    current?.scrollIntoView({ block: 'nearest' });
  }, [active]);

  let rowIndex = -1;
  return (
    <div
      role="presentation"
      onMouseDown={onClose}
      className="fixed inset-0 z-100 flex items-start justify-center overflow-y-auto bg-scrim px-4 pt-[max(24px,10vh)] pb-6 max-desktop:px-2 max-desktop:pt-3 max-desktop:pb-4"
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Search docs"
        onMouseDown={(event) => event.stopPropagation()}
        onKeyDown={onKeyDown}
        className="flex max-h-[min(480px,calc(100dvh-64px))] w-[min(720px,100%)] flex-col overflow-hidden rounded-[18px] bg-tab text-ink shadow-float inset-ring inset-ring-line focus-within:inset-ring-[color-mix(in_srgb,var(--tone-role-device)_55%,var(--tone-line))] backdrop-blur-[30px] max-desktop:max-h-[calc(100dvh-28px)]"
      >
        <div className="flex h-14 flex-none items-center gap-2.5 border-b border-line pr-4.5 pl-5.5">
          <Search aria-hidden width={18} height={18} strokeWidth={2} className="flex-none text-muted" />
          <input
            value={query}
            onChange={(event) => {
              onSearchChange(event.target.value);
              setActive(0);
            }}
            placeholder="Search docs"
            aria-label="Search the guide and developer docs"
            autoComplete="off"
            spellCheck={false}
            autoFocus
            className="h-full min-w-0 flex-1 text-[15px] text-ink outline-none placeholder:text-muted"
          />
          <button
            type="button"
            onClick={onClose}
            aria-label="Close search"
            className="caps font-sans inline-flex min-h-11 min-w-11 flex-none cursor-pointer items-center justify-center rounded-lg px-1 text-[8.5px] text-muted hover:text-ink max-desktop:px-0"
          >
            Esc
          </button>
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-2" ref={listRef} role="listbox" aria-label="Search results">
          {!query.trim() ? (
            <Hint>Search the guide and developer docs.</Hint>
          ) : isLoading && !flat.length ? (
            <Hint>Searching…</Hint>
          ) : error ? (
            <Hint>Search is unavailable right now.</Hint>
          ) : !flat.length ? (
            <Hint>No results for “{query.trim()}”.</Hint>
          ) : (
            groups.map((group) => (
              <div key={group.set} role="group" aria-label={group.title} className="not-first:mt-2">
                <div className="caps px-3 pt-3 pb-2 text-[8.5px]/[1.2] text-subtle">{group.title}</div>
                {group.rows.map((row) => {
                  rowIndex += 1;
                  const indexNow = rowIndex;
                  const isActive = indexNow === active;
                  const Icon = row.icon;
                  return (
                    <Link
                      key={row.key}
                      href={row.url}
                      role="option"
                      aria-selected={isActive}
                      data-active={isActive ? 'true' : 'false'}
                      onMouseEnter={() => setActive(indexNow)}
                      onClick={(event) => {
                        event.preventDefault();
                        go(row.url);
                      }}
                      className={`relative flex min-h-11.5 items-center gap-[11px] rounded-[10px] px-3.5 py-1.5 not-last:mb-1 max-desktop:min-h-14 pointer-coarse:min-h-14 ${
                        isActive
                          ? 'bg-raised font-semibold text-ink before:absolute before:left-0 before:h-6.5 before:w-0.5 before:rounded-full before:bg-cloud'
                          : 'font-medium text-muted'
                      }`}
                    >
                      <Icon aria-hidden width={17} height={17} strokeWidth={1.8} className="flex-none" />
                      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
                        <span className="truncate text-[13.5px]/[1.25]">{row.title}</span>
                        <span className="truncate text-[11px]/[1.3] font-normal text-faint">{row.subtitle}</span>
                      </span>
                      {isActive ? <CornerDownLeft aria-hidden width={14} height={14} className="flex-none text-muted" /> : null}
                    </Link>
                  );
                })}
              </div>
            ))
          )}
        </div>
        <div className="flex h-10.5 flex-none items-center border-t border-line px-5 max-desktop:px-2.5">
          <Key name="↑↓">Navigate</Key>
          <Key name="↵">Open</Key>
          <Key name="esc">Close</Key>
          <span className="ml-auto text-[10.5px] whitespace-nowrap text-faint max-tablet:hidden">
            Searches the guide and developer docs
          </span>
        </div>
      </div>
    </div>
  );
}
