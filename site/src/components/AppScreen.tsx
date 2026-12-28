/* Outside the class names, because a shadow of three parts is hard to read there. */
const SHADOW = {
  desktop: {
    light: '0 0 0 1px var(--tone-line), 0 50px 100px -30px #0a1a4459, 0 18px 40px -20px #0a0a0a40',
    dark: '0 0 0 1px #ffffff2e, 0 60px 120px -30px #000, 0 0 90px -30px #3468e866',
  },
  phone: {
    light: '0 0 0 1px #00000040, 0 50px 90px -30px #0a1a4473, 0 16px 36px -14px #0a0a0a59',
    dark: '0 0 0 1px #ffffff38, 0 50px 90px -30px #000',
  },
};

const GLASS = {
  desktop: 'rounded-[2.5cqw]',
  phone:
    'rounded-[15.5cqw] border-[3.7cqw] after:absolute after:top-[1.5%] after:left-1/2 after:h-[3.6%] after:w-[29%] after:-translate-x-1/2 after:rounded-full',
};

/** One theme of the screen: the device and the picture in it. */
function Glass({ device, name, theme, className = '' }: { device: 'desktop' | 'phone'; name: string; theme: 'light' | 'dark'; className?: string }) {
  const body = theme === 'light' ? 'border-[#0b0c0f] bg-canvas after:bg-black' : 'border-[#17181c] bg-black after:bg-[#131417]';
  return (
    <span className={`relative block size-full overflow-hidden ${GLASS[device]} ${body} ${className}`} style={{ boxShadow: SHADOW[device][theme] }}>
      {/* A background, so the browser skips the picture of the other theme. Safari never loads a lazy <img> in the tilted hero. */}
      <span
        className="block h-full bg-[length:100%_auto] bg-top bg-no-repeat"
        style={{ backgroundImage: `url(/screens/${device}-${name}-${theme}.webp)` }}
      />
    </span>
  );
}

/** A screen of the real app in a window or a phone. It follows the theme unless `dark`. */
export function AppScreen({
  device,
  name,
  dark = false,
  className,
}: {
  device: 'desktop' | 'phone';
  name: string;
  dark?: boolean;
  className: string;
}) {
  return (
    <span className={`@container block ${device === 'desktop' ? 'aspect-1280/800' : 'aspect-390/844'} ${className}`}>
      {dark ? null : <Glass device={device} name={name} theme="light" className="dark:hidden" />}
      <Glass device={device} name={name} theme="dark" className={dark ? '' : 'not-dark:hidden'} />
    </span>
  );
}
