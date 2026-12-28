'use client';

import { useEffect, useRef, useState } from 'react';

/**
 * The size of an element in the layout, once the browser knows it. Drawings of
 * dots are made for it: written into the page they would be larger than all
 * the text.
 */
export function useBox<T extends Element>() {
  const ref = useRef<T>(null);
  const [box, setBox] = useState<{ w: number; h: number } | null>(null);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    // Not getBoundingClientRect(): an entrance may still zoom the box.
    const observer = new ResizeObserver(([{ contentRect: rect }]) => {
      if (rect.width <= 0 || rect.height <= 0) return;
      setBox((prev) =>
        prev && Math.abs(prev.w - rect.width) < 0.5 && Math.abs(prev.h - rect.height) < 0.5
          ? prev
          : { w: rect.width, h: rect.height },
      );
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  return [ref, box] as const;
}
