'use client';

import { useEffect, useState, type ReactNode } from 'react';

export interface ArticleTocItem {
  depth: number;
  url: string;
  title: ReactNode;
}

export function ArticleToc({ items }: { items: ArticleTocItem[] }) {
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
      const threshold = 140;
      let current = headings[0].url;
      for (const heading of headings) {
        if (heading.element.getBoundingClientRect().top <= threshold) current = heading.url;
      }
      const atBottom = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 4;
      if (atBottom) current = headings[headings.length - 1].url;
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
    <nav aria-label="On this page">
      <p className="caps text-[9px]/[1.2] tracking-[1.3px] text-subtle">On this page</p>
      <ul className="mt-4">
        {items.map((item) => {
          const isActive = item.url === active;
          return (
            <li key={item.url}>
              <a
                href={item.url}
                aria-current={isActive ? 'location' : undefined}
                className={`relative block py-[7px] pl-3 text-[12.5px]/[1.3] pointer-coarse:min-h-11 ${
                  isActive
                    ? 'font-semibold text-ink before:absolute before:top-[9px] before:left-0 before:h-4 before:w-0.5 before:bg-cloud'
                    : 'font-medium text-muted hover:text-ink'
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
