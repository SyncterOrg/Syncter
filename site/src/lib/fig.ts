/* The dots of the design: glows, halos and the ends of progress bars. They use
 * the same math as the design, so they match it. */

export const ROLE = {
  device: ['#7DB2FF', '#3468E8'],
  cloud: ['#8AD1FF', '#2F7BF6'],
  green: ['#6EE7B7', '#059669'],
  amber: ['#FCD34D', '#F59E0B'],
  violet: ['#C4B5FD', '#7C3AED'],
  rose: ['#FDA4AF', '#E11D48'],
  teal: ['#5EEAD4', '#0D9488'],
} as const;

export type Role = keyof typeof ROLE;

const f2 = (n: number) => n.toFixed(2);

function inRr(px: number, py: number, x: number, y: number, w: number, h: number, r: number): boolean {
  const rad = Math.min(r, w / 2, h / 2);
  if (!(x <= px && px <= x + w && y <= py && py <= y + h)) return false;
  const cx = Math.min(Math.max(px, x + rad), x + w - rad);
  const cy = Math.min(Math.max(py, y + rad), y + h - rad);
  return (px - cx) ** 2 + (py - cy) ** 2 <= rad * rad;
}

function dotsD(pts: Array<[number, number, number]>): string {
  return pts
    .filter(([, , r]) => r > 0.15)
    .map(
      ([x, y, r]) =>
        `M${f2(x - r)} ${f2(y)}a${f2(r)} ${f2(r)} 0 1 0 ${f2(2 * r)} 0a${f2(r)} ${f2(r)} 0 1 0 ${f2(-2 * r)} 0`,
    )
    .join('');
}

function screen(
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
  step: number,
  rad: (u: number, v: number) => number,
  angle = 45,
): string {
  const ca = Math.cos((angle * Math.PI) / 180);
  const sa = Math.sin((angle * Math.PI) / 180);
  const cx = x + w / 2;
  const cy = y + h / 2;
  const n = Math.floor(Math.hypot(w, h) / 2 / step) + 2;
  const pts: Array<[number, number, number]> = [];
  for (let i = -n; i <= n; i++) {
    for (let j = -n; j <= n; j++) {
      const px = cx + (i * ca - j * sa) * step;
      const py = cy + (i * sa + j * ca) * step;
      const d = rad((px - x) / w, (py - y) / h);
      if (d > 0.15 && inRr(px, py, x + d, y + d, w - 2 * d, h - 2 * d, Math.max(0, r - d))) {
        pts.push([px, py, d]);
      }
    }
  }
  return dotsD(pts);
}

/** The dots under a button. They reach P past its edges. */
export function halo(w: number, h: number, P: number): string {
  const W = w + 2 * P;
  const H = h + 2 * P;
  return screen(-P, -P, W, H, 0, 3, (u, v) => {
    const px = u * W - P;
    const py = v * H - P;
    return 1.45 * Math.max(0, 1 - Math.hypot((px - w / 2) / (w / 2 + 14), (py - h * 0.7) / (h / 2 + 12))) ** 1.1;
  });
}

/** The light dots in the corner of a button or a tile. */
export function highlight(w: number, h: number, r: number): string {
  const rad = (u: number, v: number) => (h / 30) * Math.max(0, 1 - Math.hypot(u * w, v * h) / (h * 0.95));
  return screen(0, 0, w, h, r, 3, rad);
}

/** The glow behind a card: dots that shrink from the middle (cx, cy) to the radius R. */
export function cardGlow(w: number, h: number, cx: number, cy: number, R: number): string {
  return screen(0, 0, w, h, 0, 3.6, (u, v) => 1.55 * Math.max(0, 1 - Math.hypot(u * w - cx, v * h - cy) / R) ** 1.35);
}

/** I3 icon underglow: a flat pool of dots beneath a 36 px glyph box. */
export function iconGlow(s = 20): string {
  const cx = 18;
  const cy = 18;
  const gy = 0.56;
  const rx = 0.4;
  const ry = 0.12;
  const pw = 0.7;
  const step = s / 11;
  const x0 = cx - 0.85 * s;
  const y0 = cy - 0.85 * s;
  const W = 1.7 * s;
  const H = 1.7 * s;
  const rad = (u: number, v: number) => {
    const d = Math.hypot(
      (x0 + u * W - cx) / (rx * s),
      (y0 + v * H - cy - gy * s) / (ry * s),
    );
    return step * 0.5 * Math.max(0, 1 - d) ** pw;
  };
  return screen(x0, y0, W, H, 0, step, rad);
}

/** The length of the end of a progress bar, which breaks up into dots. */
export const PROGRESS_END = 48;

/** The end of a 4 px progress bar: the dots; the bar itself fades out under them. */
export function progressDots(): string {
  const pts: Array<[number, number, number]> = [];
  for (let row = 0; row < 2; row++) {
    for (let x = row; x <= PROGRESS_END + 2; x += 2) pts.push([x, 1 + 2 * row, Math.max(0, 1 - x / PROGRESS_END) ** 1.4]);
  }
  return dotsD(pts);
}
