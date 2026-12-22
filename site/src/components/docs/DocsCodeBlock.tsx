'use client';

import { useEffect, useRef, useState, isValidElement, type ReactNode } from 'react';
import { Check, Copy } from 'lucide-react';

function decodeEntities(value: string): string {
  return value
    .replace(/<[^>]+>/g, '')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&');
}

function extractText(node: ReactNode): string {
  if (node == null || typeof node === 'boolean') return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(extractText).join('');
  if (isValidElement(node)) {
    const props = node.props as {
      children?: ReactNode;
      dangerouslySetInnerHTML?: { __html?: string };
    };
    if (props.dangerouslySetInnerHTML?.__html) return decodeEntities(props.dangerouslySetInnerHTML.__html);
    return extractText(props.children);
  }
  return '';
}

function inferLabel(raw: string): string {
  const text = raw.trim();
  const lines = text.split('\n');
  const first = lines[0]?.trim() ?? '';
  if (lines.length > 1 && lines.slice(0, 4).filter((line) => /^[A-Z][A-Z0-9_]*=/.test(line.trim())).length >= 2) {
    return '.env';
  }
  if (/^Usage:/.test(text) || /\nUsage:\n/.test(text)) return 'Help';
  if (
    /^(\$ |# |docker |curl |cd |\.\/|flutter |go |bun |node |python|git |openssl |flutter$)/.test(first) ||
    lines.some((line) => /^\$ /.test(line.trim()))
  ) {
    return 'Terminal';
  }
  if (/^[{[]/.test(first)) return 'JSON';
  if (/^[\w.-]+:\s*$/m.test(first) && lines.length > 1) return '.env';
  return 'Code';
}

export function DocsCodeBlock({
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

  useEffect(() => {
    return () => {
      if (timer.current) window.clearTimeout(timer.current);
    };
  }, []);

  async function copy() {
    const value = preRef.current?.textContent ?? raw;
    let ok = false;
    try {
      await navigator.clipboard.writeText(value);
      ok = true;
    } catch {
      try {
        const area = document.createElement('textarea');
        area.value = value;
        area.setAttribute('readonly', 'true');
        area.style.position = 'fixed';
        area.style.opacity = '0';
        document.body.appendChild(area);
        area.select();
        ok = document.execCommand('copy');
        document.body.removeChild(area);
      } catch {
        ok = false;
      }
    }
    if (!ok) return;
    setCopied(true);
    if (timer.current) window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setCopied(false), 1600);
  }

  return (
    <div className="docs-code">
      <div className="docs-code-head">
        <span className="docs-code-label">{label.toUpperCase()}</span>
        <button type="button" className="docs-copy" onClick={copy} aria-label="Copy code">
          {copied ? (
            <Check aria-hidden width={13} height={13} strokeWidth={2} />
          ) : (
            <Copy aria-hidden width={13} height={13} strokeWidth={1.8} />
          )}
          <span aria-live="polite">{copied ? 'Copied' : 'Copy'}</span>
        </button>
      </div>
      <div className="docs-code-body">
        <pre ref={preRef} className={`shiki docs-code-pre${className ? ` ${className}` : ''}`} style={style}>
          {children}
        </pre>
      </div>
    </div>
  );
}
