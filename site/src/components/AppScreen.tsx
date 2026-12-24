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
        {/* Backgrounds, so the browser skips the picture of the other theme. Safari never loads a lazy <img> in the tilted hero. */}
        {dark ? null : <span className="app-picture art-light" style={{ backgroundImage: `url(${src}-light.webp)` }} />}
        <span className={`app-picture${dark ? '' : ' art-dark'}`} style={{ backgroundImage: `url(${src}-dark.webp)` }} />
      </span>
    </span>
  );
}
