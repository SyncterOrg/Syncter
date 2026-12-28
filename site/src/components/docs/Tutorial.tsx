import { TUTORIALS, type TutorialName } from '@/lib/tutorials';

/** The edge of a picture in the text. */
export const PICTURE_FRAME = 'rounded-[14px] ring ring-line';

/** A walkthrough; people who ask for less motion get its last picture. */
export function Tutorial({ name, framed = true }: { name: TutorialName; framed?: boolean }) {
  return (
    <picture className={framed ? 'my-4 block' : undefined}>
      <source media="(prefers-reduced-motion: reduce)" srcSet={`/tutorials/${name}.webp`} />
      {/* Not a video: Safari plays those only from a host that answers range requests. */}
      <source type="image/avif" srcSet={`/tutorials/${name}.avif`} />
      <img
        src={`/tutorials/${name}.gif`}
        alt={`Walkthrough: ${TUTORIALS[name].title}`}
        width={960}
        height={600}
        loading="lazy"
        decoding="async"
        className={framed ? PICTURE_FRAME : undefined}
      />
    </picture>
  );
}
