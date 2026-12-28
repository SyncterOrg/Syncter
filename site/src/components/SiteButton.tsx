import Link from 'next/link';
import { EARLY_ACCESS_URL } from '@/lib/site';
import { ButtonArt } from './ButtonArt';

const KIND = {
  primary: 'bg-tile-device text-white shadow-button inset-ring inset-ring-white/16',
  secondary: 'bg-canvas text-ink inset-ring inset-ring-line',
  /** On the dark picture of the docs. */
  glass: 'bg-white/5 text-white inset-ring inset-ring-white/18',
};

const SIZE = {
  nav: 'h-10 w-47.5',
  docs: 'h-9 w-45',
  sm: 'h-10 min-w-28 px-4.25',
  card: 'h-10 min-w-30 px-2.5 max-tablet:h-9 max-tablet:w-28 max-tablet:min-w-0 max-tablet:px-2 max-[361px]:w-25',
  md: 'h-12 min-w-55 px-5.5',
  lg: 'h-12.5 min-w-55 px-6',
  hero: 'h-13 w-full tablet:h-12 tablet:w-55 board:h-13.5',
};

/** The label where it is not 11.5 px. */
const LABEL: Partial<Record<keyof typeof SIZE, string>> = {
  sm: 'text-[9.5px]',
  card: 'text-[10.5px] tracking-[1px] max-tablet:text-[9.5px] max-tablet:tracking-[0.8px] max-[361px]:text-[9px] max-[361px]:tracking-[0.5px]',
};

/** `dots` draws the button as in the design: with a halo of dots under it. */
export function SiteButton({
  label = 'Get early access',
  href = EARLY_ACCESS_URL,
  kind = 'primary',
  size = 'md',
  dots = false,
  className = '',
}: {
  label?: string;
  href?: string;
  kind?: keyof typeof KIND;
  size?: keyof typeof SIZE;
  dots?: boolean;
  className?: string;
}) {
  const external = href.startsWith('http');
  const Tag = href.startsWith('/') ? Link : 'a';
  const look = dots ? (kind === 'primary' ? 'text-white' : 'text-ink') : KIND[kind];
  return (
    <Tag
      href={href}
      className={`relative inline-flex flex-none items-center justify-center rounded-xl whitespace-nowrap transition-[filter] duration-150 hover:brightness-106 active:brightness-96 pointer-coarse:min-h-11 ${look} ${SIZE[size]} ${className}`}
      {...(external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
    >
      {dots ? <ButtonArt primary={kind === 'primary'} /> : null}
      <span className={`caps relative ${LABEL[size] ?? 'text-[11.5px]'}`}>{label}</span>
    </Tag>
  );
}
