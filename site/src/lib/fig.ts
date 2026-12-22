/* Ports of the FigCraft drawing primitives used by the LH-1 landing page
 * (design/figcraft/revamp_sys.py, revamp_art.py). Keeping the same math means
 * the dot screens, halos and progress bars in the browser match the board. */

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

export function rr(x: number, y: number, w: number, h: number, r: number): string {
  const rad = Math.min(r, w / 2, h / 2);
  return (
    `M${f2(x + rad)} ${f2(y)}H${f2(x + w - rad)}A${f2(rad)} ${f2(rad)} 0 0 1 ${f2(x + w)} ${f2(y + rad)}` +
    `V${f2(y + h - rad)}A${f2(rad)} ${f2(rad)} 0 0 1 ${f2(x + w - rad)} ${f2(y + h)}` +
    `H${f2(x + rad)}A${f2(rad)} ${f2(rad)} 0 0 1 ${f2(x)} ${f2(y + h - rad)}` +
    `V${f2(y + rad)}A${f2(rad)} ${f2(rad)} 0 0 1 ${f2(x + rad)} ${f2(y)}Z`
  );
}

function inRr(px: number, py: number, x: number, y: number, w: number, h: number, r: number): boolean {
  const rad = Math.min(r, w / 2, h / 2);
  if (!(x <= px && px <= x + w && y <= py && py <= y + h)) return false;
  const cx = Math.min(Math.max(px, x + rad), x + w - rad);
  const cy = Math.min(Math.max(py, y + rad), y + h - rad);
  return (px - cx) ** 2 + (py - cy) ** 2 <= rad * rad;
}

export function dotsD(pts: Array<[number, number, number]>): string {
  return pts
    .filter(([, , r]) => r > 0.15)
    .map(
      ([x, y, r]) =>
        `M${f2(x - r)} ${f2(y)}a${f2(r)} ${f2(r)} 0 1 0 ${f2(2 * r)} 0a${f2(r)} ${f2(r)} 0 1 0 ${f2(-2 * r)} 0`,
    )
    .join('');
}

export function screen(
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

export function halo(w: number, h: number, r: number, P: number, variant: string): string {
  const W = w + 2 * P;
  const H = h + 2 * P;
  const rad = (u: number, v: number) => {
    const px = u * W - P;
    const py = v * H - P;
    if (variant === 'b') {
      const dx = Math.max(0, Math.abs(px - w / 2) - w / 2 + r);
      const dy = Math.max(0, Math.abs(py - h / 2 - 2) - h / 2 + r);
      return 1.05 * Math.min(1, Math.max(0, 1 - (Math.hypot(dx, dy) - r) / 18)) ** 2.2;
    }
    if (variant === 'c') {
      return 1.6 * Math.max(0, 1 - Math.hypot((px - w / 2) / (w * 0.3), (py - h - 1) / 9)) ** 0.8;
    }
    return 1.45 * Math.max(0, 1 - Math.hypot((px - w / 2) / (w / 2 + 14), (py - h * 0.7) / (h / 2 + 12))) ** 1.1;
  };
  return screen(-P, -P, W, H, 0, variant === 'c' ? 2.6 : 3.0, rad);
}

export function highlight(w: number, h: number, r: number, op: number, step = 3.0): string {
  const rad = (u: number, v: number) => (h / 30) * Math.max(0, 1 - Math.hypot(u * w, v * h) / (h * 0.95));
  return `<path d="${screen(0, 0, w, h, r, step, rad)}" fill="#FFFFFF" opacity="${op}"/>`;
}

export function glowRad(style: string, w: number, h: number, cx: number, cy: number, R: number) {
  return (px: number, py: number) => {
    if (style === 'G2') return 1.6 * Math.max(0, 1 - Math.hypot(w - px, py) / (R * 1.6)) ** 1.25;
    if (style === 'G3')
      return (
        1.6 *
        Math.max(0, 1 - (h - py) / (h * 0.8)) ** 1.5 *
        (0.3 + 0.7 * Math.max(0, 1 - Math.abs(px - cx) / (w * 0.75)))
      );
    if (style === 'G4')
      return (
        1.4 *
        Math.max(0, 1 - py / 34) ** 1.4 *
        (0.25 + 0.75 * Math.max(0, 1 - Math.abs(px - cx) / (w * 0.7)))
      );
    if (style === 'G5')
      return 1.7 * Math.max(0, 1 - Math.hypot((px - cx) / (R * 0.7), (py - cy - R * 0.4) / (R * 0.22))) ** 0.9;
    return 1.55 * Math.max(0, 1 - Math.hypot(px - cx, py - cy) / R) ** 1.35;
  };
}

export function cardGlow(w: number, h: number, role: Role, cx: number, cy: number, R: number): string {
  const rad = glowRad('G1', w, h, cx, cy, R);
  return screen(0, 0, w, h, 0, 3.6, (u, v) => rad(u * w, v * h));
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

/** P1 progress mark (dissolve head). Returns SVG body markup for a doc of
 * width w + 16 and height 24, with the bar starting at x = 0, y centred. */
export function progressP1(w: number, frac: number, role: Role): string {
  const a = `var(--tone-role-${role})`;
  const h = 4;
  const H = 24;
  const y0 = H / 2 - h / 2;
  const mid = H / 2;
  const fw = w * frac;
  const rows = 2;
  const step = h / rows;
  const S = Math.min(48, fw * 0.8);
  const s0 = fw - S;
  const end = Math.max(h, s0 + S * 0.55);
  const gid = `pg-${role}-${w.toFixed(1)}-${frac}`;
  const stops: Array<[number, number]> = [
    [Math.max(0, s0), 1],
    [end, 0],
  ];
  const gradient = `<defs><linearGradient id="${gid}" x1="0" y1="0" x2="1" y2="0">${stops
    .map(([sx, o]) => `<stop offset="${f2((sx - 0) / (end - 0))}" stop-color="${a}" stop-opacity="${o}"/>`)
    .join('')}</linearGradient></defs>`;
  const run = `${gradient}<path d="${rr(0, y0, end, h, h / 2)}" fill="url(#${gid})"/>`;
  const pts: Array<[number, number, number]> = [];
  for (let j = 0; j < rows; j++) {
    let px = s0 + (j % 2 ? step / 2 : 0);
    while (px <= fw + 2) {
      const r = step * 0.5 * Math.max(0, 1 - (px - s0) / S) ** 1.4;
      if (r > 0.15) pts.push([px, y0 + step * (j + 0.5), r]);
      px += step;
    }
  }
  const lattice = `<path d="${dotsD(pts)}" fill="${a}"/>`;
  const track = `<path d="${rr(0, y0, w, h, h / 2)}" fill="var(--tone-track)"/>`;
  void mid;
  return track + run + lattice;
}

export function dottedLine(x1: number, y1: number, x2: number, y2: number, step = 7, r = 1.1): string {
  const n = Math.max(1, Math.floor(Math.hypot(x2 - x1, y2 - y1) / step));
  const pts: Array<[number, number, number]> = [];
  for (let k = 0; k <= n; k++) {
    pts.push([x1 + ((x2 - x1) * k) / n, y1 + ((y2 - y1) * k) / n, r]);
  }
  return dotsD(pts);
}
