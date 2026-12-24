import { TUTORIALS, type TutorialName } from '@/lib/tutorials';

/** A walkthrough; people who ask for less motion get its last picture. */
export function Tutorial({ name }: { name: TutorialName }) {
  return (
    <picture className="docs-tutorial">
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
      />
    </picture>
  );
}
