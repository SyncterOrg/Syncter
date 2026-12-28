'use client';

import { useMemo, useSyncExternalStore } from 'react';
import Link from 'next/link';
import { ArrowUpRight } from 'lucide-react';
import { CATEGORIES, type ChangelogCategory, type ChangelogEntry } from '@/lib/changelog-shared';
import { ROLE_TEXT } from '@/lib/roles';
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
    <div className="mt-5 grid grid-cols-[220px_minmax(0,1fr)] items-start gap-15 max-desktop:grid-cols-1 max-desktop:gap-6 max-tablet:mt-4.5 max-tablet:gap-4.5">
      <aside className="pt-6.5 max-desktop:pt-0" aria-label="Filter entries">
        <p className="caps text-[9px]/[1.2] tracking-[1.3px] text-subtle max-tablet:hidden">Filter</p>
        <div
          role="group"
          aria-label="Filter by category"
          className="mt-5 flex flex-col gap-1 max-desktop:mt-3 max-desktop:flex-row max-desktop:flex-wrap max-desktop:gap-2 max-tablet:mt-0"
        >
          {FILTERS.map((item) => {
            const active = item === filter;
            return (
              <button
                key={item}
                type="button"
                aria-pressed={active}
                onClick={() => choose(item)}
                className={`relative inline-flex min-h-9.5 cursor-pointer items-center gap-2.5 rounded-[10px] px-4 text-left text-[14px] max-tablet:min-h-8.5 max-tablet:rounded-full max-tablet:px-3.5 max-tablet:text-[13px] max-tablet:inset-ring pointer-coarse:min-h-11 ${
                  active
                    ? 'bg-surface font-semibold text-ink inset-ring inset-ring-line max-tablet:bg-device/14 max-tablet:inset-ring-device/50'
                    : 'font-medium text-muted hover:text-ink max-tablet:bg-surface max-tablet:inset-ring-line'
                }`}
              >
                {active ? <span aria-hidden className="size-1.5 rounded-full bg-cloud" /> : null}
                {item}
              </button>
            );
          })}
        </div>
        <p aria-live="polite" className="mt-4.5 text-[11.5px] text-faint max-desktop:mt-3.5 max-tablet:mt-3 max-tablet:text-[12px]">
          Showing {shown.length} of {entries.length}
        </p>
      </aside>

      <div className="min-w-0">
        {shown.map((entry) => (
          <EntryRow key={entry.slug} entry={entry} />
        ))}
      </div>
    </div>
  );
}

function EntryRow({ entry }: { entry: ChangelogEntry }) {
  const columns = entry.art
    ? 'max-tablet:grid-cols-[minmax(0,1fr)_100px] max-[361px]:grid-cols-[minmax(0,1fr)_78px]'
    : 'max-tablet:grid-cols-[minmax(0,1fr)_24px]';
  return (
    <Link
      href={entry.url}
      className={`group grid grid-cols-[minmax(0,1fr)_180px] items-start gap-6 border-t border-line pt-6.5 pb-6 last:border-b max-tablet:gap-3 max-tablet:py-4.5 ${columns}`}
    >
      <div className="min-w-0">
        <p className="flex flex-wrap items-center max-tablet:gap-y-1.5">
          <span className="w-37.5 flex-none font-mono text-[10px] tracking-[0.5px] text-muted max-tablet:w-28 max-tablet:text-[10.5px]">
            {entry.dateLabel}
          </span>
          <span className={`caps text-[9px]/[1.2] tracking-[1.3px] max-tablet:text-[9.5px] ${ROLE_TEXT[entry.role]}`}>
            {entry.category}
          </span>
          {entry.prerelease ? (
            <span className="caps ml-2.5 rounded-full px-[7px] py-[3px] text-[8px]/[1.2] tracking-[1px] text-amber inset-ring inset-ring-amber/45">
              Pre-release
            </span>
          ) : null}
        </p>
        <h2 className="mt-3.5 max-w-157.5 text-[23px]/[1.15] font-[650] tracking-[-0.6px] text-ink group-hover:text-cloud max-tablet:mt-2.5 max-tablet:text-[18px] max-tablet:tracking-[-0.4px] tablet:ml-37.5">
          {entry.title}
        </h2>
        <p className="mt-2.5 max-w-157.5 text-[13px]/[1.55] text-muted max-tablet:mt-2 tablet:ml-37.5">{entry.summary}</p>
      </div>
      {entry.art ? (
        <SiteArt subject={entry.art} className="w-45 max-tablet:mt-1.5 max-tablet:w-25 max-[361px]:w-19.5" />
      ) : (
        <ArrowUpRight aria-hidden width={18} height={18} strokeWidth={2} className="mt-8 justify-self-end text-faint max-tablet:mt-6.5" />
      )}
    </Link>
  );
}
