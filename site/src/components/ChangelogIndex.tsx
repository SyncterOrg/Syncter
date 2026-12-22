'use client';

import { useMemo, useSyncExternalStore } from 'react';
import Link from 'next/link';
import { ArrowUpRight } from 'lucide-react';
import { CATEGORIES, type ChangelogCategory, type ChangelogEntry } from '@/lib/changelog-shared';
import { SiteArt } from './SiteArt';

type Filter = 'All' | ChangelogCategory;
const FILTERS: Filter[] = ['All', ...CATEGORIES];

function filterFromLocation(): Filter {
  if (typeof window === 'undefined') return 'All';
  const params = new URLSearchParams(window.location.search);
  const query = (params.get('category') || '').toLowerCase();
  const hash = window.location.hash.replace(/^#/, '').toLowerCase();
  const candidate = FILTERS.find((item) => item.toLowerCase() === query || item.toLowerCase() === hash);
  return candidate ?? 'All';
}

let currentFilter: Filter = 'All';
const filterListeners = new Set<() => void>();

function emitFilter() {
  for (const listener of filterListeners) listener();
}

function subscribeFilter(callback: () => void) {
  filterListeners.add(callback);
  const sync = () => {
    const next = filterFromLocation();
    if (next !== currentFilter) {
      currentFilter = next;
      emitFilter();
    }
  };
  sync();
  window.addEventListener('hashchange', sync);
  window.addEventListener('popstate', sync);
  return () => {
    filterListeners.delete(callback);
    window.removeEventListener('hashchange', sync);
    window.removeEventListener('popstate', sync);
  };
}

function getFilterSnapshot(): Filter {
  return currentFilter;
}

function getFilterServerSnapshot(): Filter {
  return 'All';
}

function setFilterStore(next: Filter) {
  currentFilter = next;
  const url = new URL(window.location.href);
  if (next === 'All') {
    url.searchParams.delete('category');
  } else {
    url.searchParams.set('category', next.toLowerCase());
  }
  url.hash = '';
  window.history.replaceState(null, '', `${url.pathname}${url.search}`);
  emitFilter();
}

export function ChangelogIndex({ entries }: { entries: ChangelogEntry[] }) {
  const filter = useSyncExternalStore(subscribeFilter, getFilterSnapshot, getFilterServerSnapshot);

  function choose(next: Filter) {
    setFilterStore(next);
  }

  const shown = useMemo(
    () => (filter === 'All' ? entries : entries.filter((entry) => entry.category === filter)),
    [entries, filter],
  );

  return (
    <div className="cl-index-grid">
      <aside className="cl-filter-rail" aria-label="Filter entries">
        <p className="site-cap cl-filter-kicker">FILTER</p>
        <div className="cl-filters" role="group" aria-label="Filter by category">
          {FILTERS.map((item) => {
            const active = item === filter;
            return (
              <button
                key={item}
                type="button"
                className={`cl-filter${active ? ' is-active' : ''}`}
                aria-pressed={active}
                onClick={() => choose(item)}
              >
                {active ? <span className="cl-filter-dot" aria-hidden /> : null}
                {item}
              </button>
            );
          })}
        </div>
        <p className="cl-count" aria-live="polite">
          Showing {shown.length} of {entries.length}
        </p>
      </aside>

      <div className="cl-list">
        {shown.map((entry) => (
          <Link key={entry.slug} href={entry.url} className="cl-row">
            <div className="cl-row-main">
              <p className="cl-row-meta">
                <span className="cl-row-date">{entry.dateLabel}</span>
                <span className={`site-cap cl-row-tag cl-text-${entry.role}`}>{entry.category}</span>
                {entry.prerelease ? <span className="site-cap cl-prerelease">PRE-RELEASE</span> : null}
              </p>
              <h2 className="cl-row-title">{entry.title}</h2>
              <p className="cl-row-summary">{entry.summary}</p>
            </div>
            {entry.art ? (
              <SiteArt subject={entry.art} className="cl-row-art" />
            ) : (
              <ArrowUpRight aria-hidden className="cl-row-arrow" width={18} height={18} strokeWidth={2} />
            )}
          </Link>
        ))}
      </div>
    </div>
  );
}
