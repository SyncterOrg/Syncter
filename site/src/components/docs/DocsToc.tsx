'use client';

import { useEffect, useState, type ReactNode } from 'react';

export interface TocItem {
  depth: number;
  url: string;
  title: ReactNode;
}

export function DocsToc({ items }: { items: TocItem[] }) {
  const [active, setActive] = useState(items[0]?.url ?? '');

  useEffect(() => {
    const headings = items
      .map((item) => {
        const id = item.url.replace(/^#/, '');
        const element = id ? document.getElementById(id) : null;
        return element ? { url: item.url, element } : null;
      })
      .filter((entry): entry is { url: string; element: HTMLElement } => entry !== null);

    if (!headings.length) return;
    let frame = 0;
    const update = () => {
      frame = 0;
      const threshold = 180;
      let current = headings[0].url;
      for (const heading of headings) {
        if (heading.element.getBoundingClientRect().top <= threshold) current = heading.url;
      }
      setActive(current);
    };
    const onScroll = () => {
      if (!frame) frame = window.requestAnimationFrame(update);
    };
    update();
    window.addEventListener('scroll', onScroll, { passive: true });
    window.addEventListener('resize', onScroll);
    return () => {
      if (frame) window.cancelAnimationFrame(frame);
      window.removeEventListener('scroll', onScroll);
      window.removeEventListener('resize', onScroll);
    };
  }, [items]);

  if (!items.length) return null;

  return (
    <nav aria-label="On this page" className="panel max-h-[calc(100vh-130px)] overflow-y-auto p-4">
      <div className="caps text-[8.5px]/[1.5] text-faint">On this page</div>
      <ul className="mt-2">
        {items.map((item) => {
          const isActive = item.url === active;
          return (
            <li key={item.url}>
              <a
                href={item.url}
                aria-current={isActive ? 'location' : undefined}
                className={`block py-[7px] pl-3 text-[12px]/[1.35] pointer-coarse:min-h-11 ${
                  isActive ? 'font-semibold text-ink shadow-[inset_2px_0_0_var(--tone-role-cloud)]' : 'text-muted hover:text-ink'
                }`}
              >
                {item.title}
              </a>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
