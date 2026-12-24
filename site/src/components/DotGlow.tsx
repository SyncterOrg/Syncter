'use client';

import { useEffect, useMemo, useRef, useState } from 'react';
import { cardGlow, type Role } from '@/lib/fig';

/**
 * Shared dot-screen glow. The dots
 * are generated from the design math and re-fit to the host's measured
 * box, so every page and the docs hero use the same rendering. They are not
 * in the page itself: one glow is up to 480 KB of dots.
 */
export function DotGlow({
  role,
  width,
  height,
  cx,
  cy,
  radius,
  className = '',
}: {
  role: Role;
  width: number;
  height: number;
  cx: number;
  cy: number;
  radius: number;
  className?: string;
}) {
  const ref = useRef<SVGSVGElement>(null);
  const [box, setBox] = useState<{ w: number; h: number } | null>(null);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const measure = () => {
      const rect = el.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      setBox((prev) =>
        prev && Math.abs(prev.w - rect.width) < 0.5 && Math.abs(prev.h - rect.height) < 0.5
          ? prev
          : { w: rect.width, h: rect.height },
      );
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  const w = box?.w ?? width;
  const h = box?.h ?? height;
  const scale = w / width;
  const d = useMemo(
    () => (box ? cardGlow(box.w, box.h, role, cx * scale, cy * scale, radius * scale) : undefined),
    [box, role, cx, cy, radius, scale],
  );

  return (
    <svg
      ref={ref}
      aria-hidden
      focusable="false"
      className={`dot-glow${className ? ` ${className}` : ''}`}
      viewBox={`0 0 ${w} ${h}`}
      preserveAspectRatio="none"
    >
      <path d={d} fill={`var(--tone-role-${role})`} style={{ opacity: 'var(--tone-glow-op)' }} />
    </svg>
  );
}
