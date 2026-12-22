'use client';

import { useEffect } from 'react';

function isVisible(element: Element): boolean {
  return element.getClientRects().length > 0;
}

function findTarget(key: string): HTMLElement | null {
  if (!key) return null;
  let selector: string;
  try {
    selector = `[data-anchor="${CSS.escape(key)}"]`;
  } catch {
    return null;
  }
  return (
    (Array.from(document.querySelectorAll<HTMLElement>(selector)).find(isVisible) as HTMLElement | undefined) ??
    null
  );
}

/**
 * The landing page renders three layouts in one document (1440 desktop, 390
 * phone, and the 701-1439 flow layout), switched by CSS. This routes hash
 * links to the visible layout's section instead of the first, hidden one.
 */
export function HashAnchors() {
  useEffect(() => {
    const scrollToHash = (hash: string) => {
      const target = findTarget(decodeURIComponent(hash.replace(/^#/, '')));
      if (!target) return false;
      const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      target.scrollIntoView({ behavior: reduce ? 'auto' : 'smooth', block: 'start' });
      return true;
    };
    const onClick = (event: MouseEvent) => {
      if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
        return;
      }
      const anchor = (event.target as Element | null)?.closest('a');
      if (!anchor) return;
      const href = anchor.getAttribute('href');
      if (!href || !href.includes('#')) return;
      let url: URL;
      try {
        url = new URL(href, window.location.href);
      } catch {
        return;
      }
      if (url.pathname !== window.location.pathname || !url.hash) return;
      const target = findTarget(decodeURIComponent(url.hash.slice(1)));
      if (!target) return;
      event.preventDefault();
      window.history.replaceState(null, '', url.hash);
      scrollToHash(url.hash);
    };
    const onHash = () => scrollToHash(window.location.hash);
    document.addEventListener('click', onClick);
    window.addEventListener('hashchange', onHash);
    if (window.location.hash) {
      const id = window.requestAnimationFrame(() => scrollToHash(window.location.hash));
      return () => {
        window.cancelAnimationFrame(id);
        document.removeEventListener('click', onClick);
        window.removeEventListener('hashchange', onHash);
      };
    }
    return () => {
      document.removeEventListener('click', onClick);
      window.removeEventListener('hashchange', onHash);
    };
  }, []);
  return null;
}
