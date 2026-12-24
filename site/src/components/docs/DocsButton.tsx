import Link from 'next/link';
import { LateDots } from '@/components/LateDots';
import { rr } from '@/lib/fig';
import { REPO_URL } from '@/lib/site';

/** B7e "Get early access" button with the dot underglow, at the board size. */
export function DocsButton({
  href = REPO_URL,
  label = 'Get early access',
  width = 180,
  height = 36,
}: {
  href?: string;
  label?: string;
  width?: number;
  height?: number;
}) {
  const P = 22;
  const r = Math.min(12, height / 2);
  const gradientId = `docs-btn-grad-${width}-${height}`;
  const external = href.startsWith('http');
  return (
    <Link
      href={href}
      className="docs-cta"
      style={{ width, height }}
      aria-label={label}
      {...(external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
    >
      <svg
        aria-hidden
        className="docs-cta-art"
        width={width + 2 * P}
        height={height + 2 * P}
        viewBox={`0 0 ${width + 2 * P} ${height + 2 * P}`}
        style={{ left: -P, top: -P }}
      >
        <defs>
          <linearGradient id={gradientId} x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="var(--role-device-1)" />
            <stop offset="1" stopColor="var(--role-device-2)" />
          </linearGradient>
        </defs>
        <g transform={`translate(${P} ${P})`}>
          <LateDots kind="halo" w={width} h={height} r={r} fill="var(--tone-role-device)" opacity={0.7} />
          <path d={rr(0, 0, width, height, r)} fill={`url(#${gradientId})`} />
          <LateDots kind="highlight" w={width} h={height} r={r} opacity={0.35} />
        </g>
      </svg>
      <span className="docs-cta-label">{label.toUpperCase()}</span>
    </Link>
  );
}
