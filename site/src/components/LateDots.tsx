'use client';

import { useSyncExternalStore } from 'react';
import { halo, highlight } from '@/lib/fig';

const never = () => () => {};

/**
 * The dots of a button or a tile. The browser draws them: written into the
 * page, the dots of one button weigh more than all of its text.
 */
export function LateDots({
  kind,
  w,
  h,
  r,
  fill = '#FFFFFF',
  opacity,
}: {
  kind: 'halo' | 'highlight';
  w: number;
  h: number;
  r: number;
  fill?: string;
  opacity: number;
}) {
  const inBrowser = useSyncExternalStore(never, () => true, () => false);
  if (!inBrowser) return null;
  return <path d={kind === 'halo' ? halo(w, h, r, 22, 'e') : highlight(w, h, r)} fill={fill} opacity={opacity} />;
}
