import { DotGlow } from '../DotGlow';

export function DocsHero({ subject }: { subject: string }) {
  return (
    <div className="docs-hero">
      <DotGlow
        role="cloud"
        width={760}
        height={230}
        cx={380}
        cy={110}
        radius={240}
        className="docs-hero-glow docs-hero-glow-desktop"
      />
      <DotGlow
        role="cloud"
        width={342}
        height={196}
        cx={171}
        cy={92}
        radius={170}
        className="docs-hero-glow docs-hero-glow-mobile"
      />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-light.svg`} alt="" className="art-light docs-hero-art" width={220} height={165} />
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={`/art/${subject}-dark.svg`} alt="" className="art-dark docs-hero-art" width={220} height={165} />
    </div>
  );
}
