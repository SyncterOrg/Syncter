'use client';

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { staticClient } from 'fumadocs-core/search/client/orama-static';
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

interface RawResult {
  id: string;
  url: string;
  type: 'page' | 'heading' | 'text';
  content: string;
}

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
  consumer: 'Consumer docs',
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

export function DocsSearch({
  onClose,
  registry,
}: {
  onClose: () => void;
  registry: DocEntry[];
}) {
  const router = useRouter();
  const [query, setQuery] = useState('');
  const [rows, setRows] = useState<Row[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [active, setActive] = useState(0);
  const listRef = useRef<HTMLDivElement>(null);
  const debounceRef = useRef<number | null>(null);
  const requestRef = useRef(0);
  const client = useMemo(() => staticClient({ from: '/api/search', tag: undefined, locale: undefined }), []);
  const index = useMemo(() => new Map(registry.map((entry) => [normalize(entry.url), entry])), [registry]);

  useEffect(() => {
    return () => {
      if (debounceRef.current) window.clearTimeout(debounceRef.current);
    };
  }, []);

  const runSearch = useCallback(
    (text: string) => {
      const requestId = ++requestRef.current;
      Promise.resolve(client.search(text))
        .then((results) => {
          if (requestId !== requestRef.current) return;
          const mapped: Row[] = [];
          const seen = new Set<string>();
          for (const raw of results as RawResult[]) {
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
          setRows(mapped);
          setActive(0);
          setLoading(false);
          setError(null);
        })
        .catch(() => {
          if (requestId !== requestRef.current) return;
          setRows([]);
          setLoading(false);
          setError('Search is unavailable right now.');
        });
    },
    [client, index],
  );

  const onQueryChange = useCallback(
    (value: string) => {
      setQuery(value);
      if (debounceRef.current) window.clearTimeout(debounceRef.current);
      const text = value.trim();
      if (!text) {
        requestRef.current += 1;
        setRows([]);
        setLoading(false);
        setError(null);
        return;
      }
      setLoading(true);
      debounceRef.current = window.setTimeout(() => runSearch(text), 100);
    },
    [runSearch],
  );

  const groups = useMemo<ResultGroup[]>(() => {
    const consumer = rows.filter((row) => row.set === 'consumer').slice(0, 5);
    const developer = rows.filter((row) => row.set === 'developer').slice(0, 5);
    const out: ResultGroup[] = [];
    if (consumer.length) out.push({ set: 'consumer', title: SET_TITLE.consumer, rows: consumer });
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
    <div className="docs-search-overlay" onMouseDown={onClose} role="presentation">
      <div
        className="docs-search-dialog"
        role="dialog"
        aria-modal="true"
        aria-label="Search docs"
        onMouseDown={(event) => event.stopPropagation()}
        onKeyDown={onKeyDown}
      >
        <div className="docs-search-head">
          <Search aria-hidden width={18} height={18} strokeWidth={2} className="docs-search-head-icon" />
          <input
            className="docs-search-input"
            value={query}
            onChange={(event) => onQueryChange(event.target.value)}
            placeholder="Search docs"
            aria-label="Search Consumer and Developer docs"
            autoComplete="off"
            spellCheck={false}
            autoFocus
          />
          <button type="button" className="docs-search-esc" onClick={onClose} aria-label="Close search">
            ESC
          </button>
        </div>
        <div className="docs-search-results" ref={listRef} role="listbox" aria-label="Search results">
          {!query.trim() ? (
            <p className="docs-search-hint">Search Consumer and Developer docs.</p>
          ) : loading && !flat.length ? (
            <p className="docs-search-hint">Searching…</p>
          ) : error ? (
            <p className="docs-search-hint">{error}</p>
          ) : !flat.length ? (
            <p className="docs-search-hint">No results for “{query.trim()}”.</p>
          ) : (
            groups.map((group) => (
              <div key={group.set} className="docs-search-group" role="group" aria-label={group.title}>
                <div className="docs-search-group-label">{group.title.toUpperCase()}</div>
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
                      className={`docs-search-row${isActive ? ' is-active' : ''}`}
                      onMouseEnter={() => setActive(indexNow)}
                      onClick={(event) => {
                        event.preventDefault();
                        go(row.url);
                      }}
                    >
                      <Icon aria-hidden width={17} height={17} strokeWidth={1.8} className="docs-search-row-icon" />
                      <span className="docs-search-row-text">
                        <span className="docs-search-row-title">{row.title}</span>
                        <span className="docs-search-row-sub">{row.subtitle}</span>
                      </span>
                      {isActive ? (
                        <CornerDownLeft aria-hidden width={14} height={14} className="docs-search-row-enter" />
                      ) : null}
                    </Link>
                  );
                })}
              </div>
            ))
          )}
        </div>
        <div className="docs-search-foot">
          <span className="docs-search-hint-item">
            <kbd>↑↓</kbd>
            <span>Navigate</span>
          </span>
          <span className="docs-search-hint-item">
            <kbd>↵</kbd>
            <span>Open</span>
          </span>
          <span className="docs-search-hint-item">
            <kbd>esc</kbd>
            <span>Close</span>
          </span>
          <span className="docs-search-foot-note">Searches Consumer and Developer docs</span>
        </div>
      </div>
    </div>
  );
}
