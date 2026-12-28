'use client';

import { useMemo } from 'react';
import { halo, highlight } from '@/lib/fig';
import { useBox } from './useBox';

/** How far the halo reaches past the button (`-inset-5.5`). */
const REACH = 22;

/** Light dots in the top left corner of a button or a tile. */
export function LightDots({ radius, className }: { radius: number; className: string }) {
  const [ref, box] = useBox<SVGSVGElement>();
  const d = useMemo(() => (box ? highlight(box.w, box.h, radius) : undefined), [box, radius]);
  return (
    <svg ref={ref} aria-hidden className={`absolute inset-0 size-full fill-white ${className}`}>
      <path d={d} />
    </svg>
  );
}

/** The button of the design: a halo of dots under it and light dots in its corner. */
export function ButtonArt({ primary }: { primary: boolean }) {
  const [ref, box] = useBox<HTMLSpanElement>();
  const d = useMemo(() => (box ? halo(box.w, box.h, REACH) : undefined), [box]);
  return (
    <span ref={ref} aria-hidden className="pointer-events-none absolute inset-0">
      <svg className={`absolute -inset-5.5 size-[calc(100%+44px)] opacity-70 ${primary ? 'fill-device' : 'fill-faint'}`}>
        <path d={d} transform={`translate(${REACH} ${REACH})`} />
      </svg>
      <span className={`absolute inset-0 rounded-xl ${primary ? 'bg-tile-device' : 'bg-canvas inset-ring inset-ring-line'}`} />
      {primary ? <LightDots radius={12} className="opacity-35" /> : null}
    </span>
  );
}
