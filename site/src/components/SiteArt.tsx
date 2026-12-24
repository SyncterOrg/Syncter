export function SiteArt({
  subject,
  className = '',
  alt = '',
}: {
  subject: string;
  className?: string;
  alt?: string;
}) {
  return (
    <span className={`site-art${className ? ` ${className}` : ''}`}>
      {/* Lazy, so the browser skips the picture of the other theme. */}
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-light.svg`} alt={alt} className="art-light" loading="lazy" />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-dark.svg`} alt={alt} className="art-dark" loading="lazy" />
    </span>
  );
}
