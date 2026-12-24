/** A screen of the real app in a window or a phone. It follows the theme unless `dark`. */
export function AppScreen({
  device,
  name,
  dark = false,
}: {
  device: 'desktop' | 'phone';
  name: string;
  dark?: boolean;
}) {
  const src = `/screens/${device}-${name}`;
  return (
    <span className={`app-${device}${dark ? ' is-dark' : ''}`}>
      <span className="app-glass">
        {/* Lazy, so the browser skips the picture of the other theme. */}
        {dark ? null : (
          // eslint-disable-next-line @next/next/no-img-element
          <img src={`${src}-light.webp`} alt="" className="art-light" loading="lazy" decoding="async" />
        )}
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={`${src}-dark.webp`} alt="" className={dark ? undefined : 'art-dark'} loading="lazy" decoding="async" />
      </span>
    </span>
  );
}
