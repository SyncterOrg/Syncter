import type { CSSProperties, ReactNode } from 'react';
import {
  BrushCleaning,
  ChevronUp,
  Cloud,
  HardDriveUpload,
  Laptop,
  RotateCcw,
  type LucideIcon,
} from 'lucide-react';
import { dottedLine, progressP1, rr, type Role } from '@/lib/fig';
import { DotGlow } from './DotGlow';
import { LateDots } from './LateDots';

export const u = (px: number) => `calc(${px} * var(--u))`;

export const ICONS: Record<string, LucideIcon> = {
  'hard-drive-upload': HardDriveUpload,
  'rotate-ccw': RotateCcw,
  'brush-cleaning': BrushCleaning,
  laptop: Laptop,
  cloud: Cloud,
};

const PROVIDER_FILES: Record<string, string> = {
  'google-drive': 'google-drive',
  onedrive: 'onedrive',
  dropbox: 'dropbox',
  cloudflare: 'cloudflare',
  backblaze: 'backblaze',
  'amazon-s3': 'amazon-s3',
};

export function Glyph({
  name,
  size,
  color = '#FFFFFF',
  strokeWidth = 2,
  unit = true,
}: {
  name: string;
  size: number;
  color?: string;
  strokeWidth?: number;
  unit?: boolean;
}) {
  const Icon = ICONS[name];
  if (!Icon) return null;
  const dim = unit ? u(size) : size;
  return (
    <Icon
      aria-hidden
      width={dim}
      height={dim}
      strokeWidth={strokeWidth}
      style={{ color, display: 'block' }}
    />
  );
}

/** H3 halftone illustration, theme-switched with CSS. */
export function Art({ subject, x, y, w, alt = '' }: { subject: string; x: number; y: number; w: number; alt?: string }) {
  const h = w * 0.75;
  const style: CSSProperties = {
    position: 'absolute',
    left: u(x),
    top: u(y),
    width: u(w),
    height: u(h),
  };
  return (
    <>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-light.svg`} alt={alt} className="art-light" loading="lazy" style={style} />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-dark.svg`} alt={alt} className="art-dark" loading="lazy" style={style} />
    </>
  );
}

export function Mark({
  variant,
  x,
  y,
  size,
  opacity,
}: {
  variant: 'hero' | 'hinge' | 'lane' | 'lane-phone' | 'cta' | 'phone';
  x: number;
  y: number;
  size: number;
  opacity?: number;
}) {
  const style: CSSProperties = {
    position: 'absolute',
    left: u(x),
    top: u(y),
    width: u(size),
    height: u(size),
    opacity,
  };
  return (
    <>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/mark-${variant}-light.svg`} alt="" aria-hidden className={`tone-mark-${variant} art-light`} loading="lazy" style={style} />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/mark-${variant}-dark.svg`} alt="" aria-hidden className={`tone-mark-${variant} art-dark`} loading="lazy" style={style} />
    </>
  );
}

export function Logo({ x, y, size }: { x: number; y: number; size: number }) {
  const style: CSSProperties = { position: 'absolute', left: u(x), top: u(y), width: u(size), height: u(size) };
  return (
    <>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo-black.svg" alt="Syncter" className="logo-light" style={style} />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo-white.svg" alt="Syncter" className="logo-dark" style={style} />
    </>
  );
}

export function ProviderIcon({ provider, x, y, size }: { provider: string; x: number; y: number; size: number }) {
  const file = PROVIDER_FILES[provider] ?? provider;
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img
      src={`/icons/providers/${file}.svg`}
      alt=""
      aria-hidden
      style={{ position: 'absolute', left: u(x), top: u(y), height: u(size), width: 'auto' }}
    />
  );
}

/** R1 role tile (or neutral provider tile). */
export function Tile({
  role,
  icon,
  provider,
  x,
  y,
  size = 40,
}: {
  role?: Role;
  icon?: string;
  provider?: string;
  x: number;
  y: number;
  size?: number;
}) {
  const r = size * 0.28;
  if (provider) {
    const neutral = 'var(--tone-provider-tile)';
    return (
      <div style={{ position: 'absolute', left: u(x), top: u(y), width: u(size), height: u(size) }}>
        <svg width={u(size)} height={u(size)} viewBox={`0 0 ${size} ${size}`} style={{ display: 'block' }}>
          <path d={rr(0.5, 0.5, size - 1, size - 1, r)} fill={neutral} stroke="var(--tone-line)" strokeWidth={1} />
        </svg>
        <ProviderIcon provider={provider} x={size * 0.26} y={size * 0.26} size={size * 0.48} />
      </div>
    );
  }
  const roleName = role ?? 'device';
  return (
    <div style={{ position: 'absolute', left: u(x), top: u(y), width: u(size), height: u(size) }}>
      <svg width={u(size)} height={u(size)} viewBox={`0 0 ${size} ${size}`} style={{ display: 'block' }}>
        <path d={rr(0, 0, size, size, r)} fill={`url(#tone-grad-${roleName})`} />
        <LateDots kind="highlight" w={size} h={size} r={r} opacity={0.5} />
      </svg>
      {icon ? (
        <div
          style={{
            position: 'absolute',
            inset: 0,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <Glyph name={icon} size={size * 0.5} />
        </div>
      ) : null}
    </div>
  );
}

/** B7e button with halo underglow, gradient (primary) or hairline (secondary). */
export function Button({
  label,
  x,
  y,
  w,
  h,
  kind = 'primary',
  href,
}: {
  label: string;
  x: number;
  y: number;
  w: number;
  h: number;
  kind?: 'primary' | 'secondary';
  href: string;
}) {
  const P = 22;
  const r = Math.min(12, h / 2);
  const glow = kind === 'primary' ? 'var(--tone-role-device)' : 'var(--tone-faint)';
  const ink = kind === 'primary' ? '#FFFFFF' : 'var(--tone-ink)';
  const external = /^https?:\/\//.test(href);
  return (
    <a
      href={href}
      className="tone-button"
      style={{ left: u(x), top: u(y), width: u(w), height: u(h) }}
      {...(external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
    >
      <svg
        aria-hidden
        width={u(w + 2 * P)}
        height={u(h + 2 * P)}
        viewBox={`0 0 ${w + 2 * P} ${h + 2 * P}`}
        style={{ position: 'absolute', left: u(-P), top: u(-P), display: 'block', pointerEvents: 'none' }}
      >
        <g transform={`translate(${P} ${P})`}>
          <LateDots kind="halo" w={w} h={h} r={r} fill={glow} opacity={0.7} />
          {kind === 'primary' ? (
            <>
              <path d={rr(0, 0, w, h, r)} fill="url(#tone-grad-device)" />
              <LateDots kind="highlight" w={w} h={h} r={r} opacity={0.35} />
            </>
          ) : (
            <path d={rr(0.5, 0.5, w - 1, h - 1, r)} fill="var(--tone-canvas)" stroke="var(--tone-line)" />
          )}
        </g>
      </svg>
      <span
        className="tone-cap tone-button-label"
        style={{ color: ink, fontSize: u(11.5), letterSpacing: u(1.4), top: u(h / 2 - 8) }}
      >
        {label.toUpperCase()}
      </span>
    </a>
  );
}

/** A single-line mono cap label at absolute coordinates. */
export function Cap({
  text,
  x,
  y,
  color,
  size = 10,
  w,
  align = 'left',
  weight = 400,
}: {
  text: string;
  x: number;
  y: number;
  color: string;
  size?: number;
  w?: number;
  align?: 'left' | 'center' | 'right';
  weight?: number;
}) {
  return (
    <span
      className="tone-cap"
      style={{
        position: 'absolute',
        left: u(x),
        top: u(y),
        width: w != null ? u(w) : undefined,
        fontSize: u(size),
        letterSpacing: u(1.4),
        color,
        textAlign: w != null ? align : undefined,
        fontWeight: weight,
      }}
    >
      {text.toUpperCase()}
    </span>
  );
}

export function Txt({
  x,
  y,
  w,
  size,
  weight = 400,
  color = 'var(--tone-ink)',
  tracking,
  line,
  align = 'left',
  mono = false,
  children,
  nowrap,
}: {
  x: number;
  y: number;
  w?: number;
  size: number;
  weight?: number;
  color?: string;
  tracking?: number;
  line?: number;
  align?: 'left' | 'center' | 'right';
  mono?: boolean;
  children: ReactNode;
  nowrap?: boolean;
}) {
  const stringChild = typeof children === 'string' ? children : '';
  const hasNewline = stringChild.includes('\n');
  return (
    <span
      style={{
        position: 'absolute',
        left: u(x),
        top: u(y),
        width: w != null ? u(w) : undefined,
        fontSize: u(size),
        fontWeight: weight,
        color,
        letterSpacing: tracking != null ? u(tracking) : undefined,
        lineHeight: line,
        textAlign: w != null ? align : undefined,
        fontFamily: mono ? 'var(--font-jetbrains), monospace' : undefined,
        whiteSpace: w != null ? 'pre-wrap' : nowrap || hasNewline ? 'pre' : 'nowrap',
        display: w != null ? 'block' : undefined,
      }}
    >
      {children}
    </span>
  );
}

/** N1 activity pill, riding a lane. */
export function Pill({
  x,
  y,
  w,
  job,
  more = 0,
}: {
  x: number;
  y: number;
  w: number;
  job: { role: Role; icon: string; title: string; frac: number | null };
  more?: number;
}) {
  const { role, icon, title: fullTitle, frac } = job;
  const pct = frac != null ? ` · ${Math.round(frac * 100)}%` : '';
  const fit = Math.floor((w - 58 - (more ? 86 : 40)) / 7.5) - pct.length;
  let title = fullTitle;
  if (title.length > fit) title = title.slice(0, fit - 1).trimEnd() + '…';
  const barW = w - 152;
  return (
    <div className="tone-pill" style={{ left: u(x), top: u(y), width: u(w), height: u(58) }}>
      <Tile role={role} icon={icon} x={12} y={12} size={34} />
      <Txt x={58} y={11} size={14} weight={600} nowrap>
        {title + pct}
      </Txt>
      {frac != null ? (
        <svg
          aria-hidden
          width={u(barW + 16)}
          height={u(24)}
          viewBox={`0 0 ${barW + 16} 24`}
          style={{ position: 'absolute', left: u(58), top: u(28), display: 'block', overflow: 'visible' }}
          dangerouslySetInnerHTML={{ __html: progressP1(barW, frac, role) }}
        />
      ) : null}
      {more ? (
        <>
          <div
            style={{
              position: 'absolute',
              left: u(w - 78),
              top: u(17),
              width: u(36),
              height: u(24),
              borderRadius: u(12),
              background: 'var(--tone-raised)',
            }}
          />
          <span
            style={{
              position: 'absolute',
              left: u(w - 78),
              top: u(21),
              width: u(36),
              textAlign: 'center',
              fontSize: u(12),
              fontWeight: 600,
              color: 'var(--tone-ink)',
              lineHeight: 1,
            }}
          >
            +{more}
          </span>
        </>
      ) : null}
      <span style={{ position: 'absolute', left: u(w - 32), top: u(20), color: 'var(--tone-muted)', lineHeight: 0 }}>
        <ChevronUp aria-hidden width={u(18)} height={u(18)} strokeWidth={2.4} />
      </span>
    </div>
  );
}

/** Hairline card with optional G1 dot glow behind the art. */
export function Card({
  x,
  y,
  w,
  h,
  glow,
  children,
  style,
}: {
  x: number;
  y: number;
  w: number;
  h: number;
  glow?: { role: Role; cx: number; cy: number; R: number };
  children?: ReactNode;
  style?: CSSProperties;
}) {
  return (
    <div
      className="tone-card"
      style={{
        position: 'absolute',
        left: u(x),
        top: u(y),
        width: u(w),
        height: u(h),
        borderRadius: u(16),
        background: 'var(--tone-surface)',
        boxShadow: `inset 0 0 0 ${u(1)} var(--tone-line)`,
        overflow: 'hidden',
        ...style,
      }}
    >
      {glow ? (
        <DotGlow role={glow.role} width={w} height={h} cx={glow.cx} cy={glow.cy} radius={glow.R} />
      ) : null}
      {children}
    </div>
  );
}

export function Dotted({
  x = 0,
  y = 0,
  x1,
  y1,
  x2,
  y2,
  color = 'var(--tone-faint)',
  opacity,
  step = 7,
  r = 1.1,
}: {
  x?: number;
  y?: number;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  color?: string;
  opacity?: number;
  step?: number;
  r?: number;
}) {
  const w = Math.max(x1, x2) + 4;
  const h = Math.max(y1, y2) + 4;
  return (
    <svg
      aria-hidden
      className="tone-dotted"
      width={u(w)}
      height={u(h)}
      viewBox={`0 0 ${w} ${h}`}
      style={{
        position: 'absolute',
        left: u(x),
        top: u(y),
        display: 'block',
        overflow: 'visible',
        opacity,
      }}
    >
      <path d={dottedLine(x1, y1, x2, y2, step, r)} fill={color} />
    </svg>
  );
}

