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
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-light.svg`} alt={alt} className="art-light" />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-dark.svg`} alt={alt} className="art-dark" />
    </span>
  );
}
