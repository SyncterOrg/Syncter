'use client';

import { useMemo } from 'react';
import { cardGlow, type Role } from '@/lib/fig';
import { useBox } from './useBox';

/**
 * A glow of dots behind a card. `width`, `cx`, `cy` and `radius` are the numbers
 * of the design; they scale with the card. The card needs `relative isolate`.
 */
export function DotGlow({
  role,
  width,
  cx,
  cy,
  radius,
  className = '',
}: {
  role: Role;
  width: number;
  cx: number;
  cy: number;
  radius: number;
  className?: string;
}) {
  const [ref, box] = useBox<SVGSVGElement>();
  const d = useMemo(() => {
    if (!box) return undefined;
    const scale = box.w / width;
    return cardGlow(box.w, box.h, cx * scale, cy * scale, radius * scale);
  }, [box, width, cx, cy, radius]);

  return (
    <svg ref={ref} aria-hidden focusable="false" className={`pointer-events-none absolute inset-0 -z-1 size-full ${className}`}>
      <path d={d} fill={`var(--tone-role-${role})`} opacity="var(--tone-glow-op)" />
    </svg>
  );
}
