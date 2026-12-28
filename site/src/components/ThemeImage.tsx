/** A picture that has a light and a dark version. Lazy, so the browser skips the one of the other theme. */
export function ThemeImage({
  light,
  dark,
  alt = '',
  className = '',
  lazy = true,
}: {
  light: string;
  dark: string;
  alt?: string;
  className?: string;
  lazy?: boolean;
}) {
  const loading = lazy ? 'lazy' : undefined;
  return (
    <>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={light} alt={alt} loading={loading} className={`dark:hidden ${className}`} />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={dark} alt={alt} loading={loading} className={`not-dark:hidden ${className}`} />
    </>
  );
}

export function LogoMark({ className }: { className: string }) {
  return <ThemeImage light="/logo-black.svg" dark="/logo-white.svg" lazy={false} className={className} />;
}
