import Link from 'next/link';

export default function DocsIndex() {
  return (
    <main style={{ padding: 48, fontFamily: 'Inter, sans-serif' }}>
      <meta httpEquiv="refresh" content="0; url=/docs/consumer/" />
      <h1>Syncter Docs</h1>
      <p>
        Choose a set: <Link href="/docs/consumer/">Consumer docs</Link> or{' '}
        <Link href="/docs/developer/">Developer docs</Link>.
      </p>
    </main>
  );
}
