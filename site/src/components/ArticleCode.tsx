'use client';

import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Check, Copy } from 'lucide-react';
import { isValidElement } from 'react';

function extractText(node: ReactNode): string {
  if (node == null || typeof node === 'boolean') return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(extractText).join('');
  if (isValidElement(node)) {
    const props = node.props as { children?: ReactNode; dangerouslySetInnerHTML?: { __html?: string } };
    if (props.dangerouslySetInnerHTML?.__html) {
      return props.dangerouslySetInnerHTML.__html.replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
    }
    return extractText(props.children);
  }
  return '';
}

function inferLabel(raw: string): string {
  const first = raw.trim().split('\n')[0]?.trim() ?? '';
  if (/^(syncter|\$ |# )/.test(first)) return 'Terminal';
  if (first.startsWith('{') || first.startsWith('[')) return 'Synced documents';
  return 'Code';
}

export function ArticleCode({
  children,
  className,
  style,
}: {
  children?: ReactNode;
  className?: string;
  style?: React.CSSProperties;
}) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<number | null>(null);
  const preRef = useRef<HTMLPreElement>(null);
  const raw = extractText(children);
  const label = inferLabel(raw);

  useEffect(() => () => {
    if (timer.current) window.clearTimeout(timer.current);
  }, []);

  async function copy() {
    const value = preRef.current?.textContent ?? raw;
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setCopied(false), 1600);
    } catch {
      // Leave the text selectable when the clipboard API is unavailable.
    }
  }

  return (
    <div className="cl-code-card">
      <div className="cl-code-head">
        <span className="site-cap cl-code-label">{label}</span>
        <button type="button" className="cl-code-copy" onClick={copy} aria-label="Copy code">
          {copied ? <Check aria-hidden width={13} height={13} /> : <Copy aria-hidden width={13} height={13} />}
          <span aria-live="polite">{copied ? 'Copied' : 'Copy'}</span>
        </button>
      </div>
      <pre ref={preRef} className={`cl-code-pre${className ? ` ${className}` : ''}`} style={style}>
        {children}
      </pre>
    </div>
  );
}
