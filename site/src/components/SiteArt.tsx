import { ThemeImage } from './ThemeImage';

/** A 4:3 picture from public/art in the colours of the theme. */
export function SiteArt({ subject, className = '' }: { subject: string; className?: string }) {
  return (
    <span className={`relative block aspect-4/3 ${className}`}>
      <ThemeImage
        light={`/art/${subject}-light.svg`}
        dark={`/art/${subject}-dark.svg`}
        className="absolute inset-0 size-full object-contain"
      />
    </span>
  );
}
