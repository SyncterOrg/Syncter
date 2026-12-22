import Link from 'next/link';
import { FOOTER_COLS, FOOTER_LINE } from '@/lib/site';

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="site-footer-inner">
        <div className="site-footer-rule" aria-hidden />
        <div className="site-footer-grid">
          <Link href="/" className="site-footer-brand" aria-label="Syncter home">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/logo-black.svg" alt="" aria-hidden className="logo-light site-footer-mark" />
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/logo-white.svg" alt="" aria-hidden className="logo-dark site-footer-mark" />
            <span>Syncter</span>
          </Link>
          {FOOTER_COLS.map((col) => (
            <div className="site-footer-col" key={col.head}>
              <p className="site-footer-head">{col.head}</p>
              <ul className="site-footer-list">
                {col.items.map((item) => (
                  <li key={item.label}>
                    {item.href ? (
                      <Link href={item.href} className="site-footer-link">
                        {item.label}
                      </Link>
                    ) : (
                      <span className="site-footer-text">{item.label}</span>
                    )}
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
        <p className="site-footer-line">{FOOTER_LINE}</p>
      </div>
    </footer>
  );
}
