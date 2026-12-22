import Link from 'next/link';
import { EARLY_ACCESS_URL } from '@/lib/site';

export function SiteButton({
  label = 'Get early access',
  href = EARLY_ACCESS_URL,
  kind = 'primary',
  size = 'md',
  className = '',
}: {
  label?: string;
  href?: string;
  kind?: 'primary' | 'secondary';
  size?: 'nav' | 'sm' | 'md' | 'lg';
  className?: string;
}) {
  const classes = `site-btn site-btn-${kind} site-btn-${size}${className ? ` ${className}` : ''}`;
  const content = <span className="site-btn-label">{label.toUpperCase()}</span>;
  if (href.startsWith('/')) {
    return (
      <Link href={href} className={classes}>
        {content}
      </Link>
    );
  }
  const external = href.startsWith('http');
  return (
    <a
      href={href}
      className={classes}
      {...(external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
    >
      {content}
    </a>
  );
}
