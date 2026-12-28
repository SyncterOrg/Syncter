'use client';

import { useEffect, useRef, useState, type ComponentProps } from 'react';
import { Check, Copy } from 'lucide-react';

export function ArticleCode({ label, children, className, style }: ComponentProps<'pre'> & { label: string }) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<number | null>(null);
  const preRef = useRef<HTMLPreElement>(null);

  useEffect(() => () => {
    if (timer.current) window.clearTimeout(timer.current);
  }, []);

  async function copy() {
    const value = preRef.current?.textContent ?? '';
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setCopied(false), 1600);
    } catch {
      // Leave the text selectable when the clipboard API is unavailable.
    }
  }

  const Icon = copied ? Check : Copy;
  return (
    <div className="panel mt-4.5 overflow-hidden rounded-[14px]">
      <div className="flex h-10.5 items-center justify-between border-b border-line px-4.5 max-tablet:h-10 max-tablet:px-3.5">
        <span className="caps text-[9.5px]/[1.2] tracking-[1.3px] text-muted">{label}</span>
        <button
          type="button"
          onClick={copy}
          aria-label="Copy code"
          className="inline-flex h-6.5 cursor-pointer items-center gap-1.5 rounded-lg px-2.5 font-mono text-[10px] text-muted inset-ring inset-ring-line pointer-coarse:min-h-11"
        >
          <Icon aria-hidden width={13} height={13} />
          <span aria-live="polite">{copied ? 'Copied' : 'Copy'}</span>
        </button>
      </div>
      <pre
        ref={preRef}
        style={style}
        className={`overflow-x-auto px-4.5 pt-3.5 pb-4 text-[12px]/[1.75] text-ink max-tablet:px-3.5 max-tablet:pt-3 max-tablet:pb-3.5 max-tablet:text-[10.5px]/[1.65] ${className ?? ''}`}
      >
        {children}
      </pre>
    </div>
  );
}
