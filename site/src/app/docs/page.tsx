import Link from 'next/link';

export default function DocsIndex() {
  return (
    <main style={{ padding: 48, fontFamily: 'Inter, sans-serif' }}>
      <meta httpEquiv="refresh" content="0; url=/docs/guide/" />
      <h1>Syncter Docs</h1>
      <p>
        Choose a set: <Link href="/docs/guide/">Guide</Link> or{' '}
        <Link href="/docs/developer/">Developer docs</Link>.
      </p>
    </main>
  );
}
