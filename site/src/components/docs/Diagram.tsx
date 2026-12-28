import { DIAGRAMS, type DiagramEdge, type DiagramName, type DiagramNode, type DiagramSpec } from '@/lib/diagrams';

const role = (name: string) => `var(--tone-role-${name})`;

/** Dots along a line. */
const LINE = 'fill-none stroke-[2.2] [stroke-dasharray:0_6] [stroke-linecap:round]';
/** The outline keeps a label readable where a line runs behind it. */
const LABEL = 'fill-muted stroke-canvas stroke-[5px] font-mono text-[10px] [paint-order:stroke] [stroke-linejoin:round]';

/** An arrow head at the end of the line that runs from a to b. */
function Head({ a, b, color }: { a: number[]; b: number[]; color: string }) {
  const angle = (Math.atan2(b[1] - a[1], b[0] - a[0]) * 180) / Math.PI;
  return <path d="M-7 -4L0 0L-7 4Z" fill={color} transform={`translate(${b[0]} ${b[1]}) rotate(${angle})`} />;
}

/** The end of a line, moved back so that no dot sits under the arrow head. */
const back = (end: number[], before: number[]) => [
  end[0] - Math.sign(end[0] - before[0]) * 7,
  end[1] - Math.sign(end[1] - before[1]) * 7,
];

function Edge({ edge }: { edge: DiagramEdge }) {
  const { points } = edge;
  const last = points.length - 1;
  const color = edge.role ? role(edge.role) : 'var(--tone-muted)';
  const line: number[][] = [...points];
  line[last] = back(points[last], points[last - 1]);
  if (edge.both) line[0] = back(points[0], points[1]);
  return (
    <>
      <path className={LINE} d={`M${line.map((p) => p.join(' ')).join('L')}`} stroke={color} />
      <Head a={points[last - 1]} b={points[last]} color={color} />
      {edge.both ? <Head a={points[1]} b={points[0]} color={color} /> : null}
    </>
  );
}

function EdgeLabel({ edge }: { edge: DiagramEdge }) {
  if (!edge.label) return null;
  const [a, b] = [edge.points[0], edge.points[edge.points.length - 1]];
  const [x, y] = edge.at ?? [(a[0] + b[0]) / 2, a[1] - 8];
  return (
    <text className={LABEL} x={x} y={y} textAnchor="middle">
      {edge.num ? <tspan className="fill-ink font-bold">{edge.num} </tspan> : null}
      {edge.label}
    </text>
  );
}

function Box({ node, id }: { node: DiagramNode; id: string }) {
  const { x, y, w, h, icon: Icon } = node;
  const middle = y + h / 2;
  const text = x + (Icon ? 52 : node.num ? 36 : 14);
  return (
    <>
      {node.hi ? (
        <ellipse cx={x + w / 2} cy={y + h} rx={w * 0.62} ry={34} fill={`url(#${id}-glow)`} mask={`url(#${id}-dots)`} />
      ) : null}
      <rect
        x={x + 0.5}
        y={y + 0.5}
        width={w - 1}
        height={h - 1}
        rx={12}
        fill="var(--tone-canvas)"
        stroke={node.hi ? role(node.role) : 'var(--tone-line)'}
      />
      {Icon ? (
        <>
          <rect x={x + 10} y={middle - 16} width={32} height={32} rx={9} fill={`url(#tone-grad-${node.role})`} />
          <Icon x={x + 18} y={middle - 8} width={16} height={16} color="#fff" aria-hidden />
        </>
      ) : null}
      {node.num ? (
        <text className="text-[20px] font-bold" x={x + 14} y={middle + 7} fill={role(node.role)}>
          {node.num}
        </text>
      ) : null}
      <text className="fill-ink text-[13px] font-semibold" x={text} y={middle - 3}>
        {node.title}
      </text>
      <text className="fill-muted font-mono text-[10px]" x={text} y={middle + 13}>
        {node.sub}
      </text>
      {node.right ? (
        <text className="fill-muted font-mono text-[10px]" x={x + w - 14} y={middle + 4} textAnchor="end">
          {node.right}
        </text>
      ) : null}
    </>
  );
}

export function Diagram({ name }: { name: DiagramName }) {
  const spec: DiagramSpec = DIAGRAMS[name];
  const nodes = spec.nodes ?? [];
  const edges = spec.edges ?? [];
  const id = `diagram-${name}`;
  const main = nodes.find((node) => node.hi);
  return (
    <figure className="my-6.5">
      {/* The box scrolls sideways on a phone, so the keyboard must reach it. */}
      <div className="overflow-x-auto" tabIndex={0} role="group" aria-label={spec.title}>
        <svg className="w-full min-w-160" viewBox={`-1 -1 690 ${spec.h + 6}`} role="img" aria-label={`${spec.title}. ${spec.about}`}>
          {main ? (
            <defs>
              <pattern id={`${id}-dot`} width={5} height={5} patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
                <circle cx={2.5} cy={2.5} r={1.1} fill="#fff" />
              </pattern>
              <mask id={`${id}-dots`} maskUnits="userSpaceOnUse" x={-80} y={-80} width={850} height={spec.h + 160}>
                <rect x={-80} y={-80} width={850} height={spec.h + 160} fill={`url(#${id}-dot)`} />
              </mask>
              <radialGradient id={`${id}-glow`}>
                <stop offset={0} stopColor={role(main.role)} stopOpacity={0.55} />
                <stop offset={1} stopColor={role(main.role)} stopOpacity={0} />
              </radialGradient>
            </defs>
          ) : null}
          {spec.zones?.map((zone) => (
            <g key={zone.title}>
              <rect
                x={zone.x + 0.5}
                y={zone.y + 0.5}
                width={zone.w - 1}
                height={zone.h - 1}
                rx={16}
                fill="var(--tone-surface)"
                stroke="var(--tone-line)"
              />
              <text className="fill-ink text-[12px] font-semibold" x={zone.x + 16} y={zone.y + 21}>
                {zone.title}
              </text>
            </g>
          ))}
          {spec.lifelines?.map((x) => (
            <line key={x} className="stroke-faint/60 [stroke-dasharray:3_5]" x1={x} x2={x} y1={56} y2={spec.h - 32} />
          ))}
          {edges.map((edge, i) => (
            <Edge key={i} edge={edge} />
          ))}
          {nodes.map((node, i) => (
            <Box key={i} node={node} id={id} />
          ))}
          {edges.map((edge, i) => (
            <EdgeLabel key={i} edge={edge} />
          ))}
          {spec.columns?.map((column, i) => (
            <g key={column.title} transform={`translate(${i * 175} 0)`}>
              <rect x={0.5} y={0.5} width={162} height={spec.h - 1} rx={14} fill="var(--tone-surface)" stroke="var(--tone-line)" />
              <circle cx={18} cy={21} r={4} fill={role(column.role)} />
              <text className="fill-ink text-[13px] font-semibold" x={30} y={25}>
                {column.title}
              </text>
              {column.items.map((item, k) => {
                const second = item.startsWith(' ');
                return (
                  <text key={item} className="fill-muted text-[12px]" x={second ? 22 : 14} y={60 + k * 24 - (second ? 6 : 0)}>
                    {item.trim()}
                  </text>
                );
              })}
            </g>
          ))}
          {spec.notes?.map((note) => (
            <text key={note.text} className="fill-muted text-[11.5px]" x={note.x} y={note.y}>
              {note.text}
            </text>
          ))}
        </svg>
      </div>
      <figcaption className="mt-2.5 text-[13px]/[1.5] text-muted">
        <b className="font-semibold text-ink">{spec.title}.</b> {spec.about}
      </figcaption>
    </figure>
  );
}
