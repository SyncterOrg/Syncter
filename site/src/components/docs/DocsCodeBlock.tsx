'use client';

import { useEffect, useRef, useState, type ComponentProps } from 'react';
import { Check, Copy } from 'lucide-react';

export function DocsCodeBlock({ label, children, className, style }: ComponentProps<'pre'> & { label: string }) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<number | null>(null);
  const preRef = useRef<HTMLPreElement>(null);

  useEffect(() => {
    return () => {
      if (timer.current) window.clearTimeout(timer.current);
    };
  }, []);

  async function copy() {
    const value = preRef.current?.textContent ?? '';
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

  const Icon = copied ? Check : Copy;
  return (
    <div className="panel mt-1 mb-6 overflow-hidden">
      <div className="flex h-10.5 items-center justify-between border-b border-line pr-[9px] pl-4.5 max-desktop:pr-2 max-desktop:pl-3.5">
        <span className="caps text-[9.5px] leading-[inherit] text-muted">{label}</span>
        <button
          type="button"
          onClick={copy}
          aria-label="Copy code"
          className="relative inline-flex h-6.5 cursor-pointer items-center gap-1.5 rounded-lg border border-line px-2.5 text-[10.5px] text-muted hover:border-faint hover:text-ink pointer-coarse:after:absolute pointer-coarse:after:-inset-[9px]"
        >
          <Icon aria-hidden width={13} height={13} strokeWidth={copied ? 2 : 1.8} />
          <span aria-live="polite">{copied ? 'Copied' : 'Copy'}</span>
        </button>
      </div>
      <div className="overflow-x-auto">
        <pre
          ref={preRef}
          style={style}
          className={`shiki [&_.line]:px-0! px-4.5 pt-3.5 pb-4 text-[12.5px]/[21px] text-ink max-desktop:px-3.5 max-desktop:pt-[11px] max-desktop:pb-[13px] max-desktop:text-[11.5px]/5 max-tablet:text-[10px]/4.5 ${className ?? ''}`}
        >
          {children}
        </pre>
      </div>
    </div>
  );
}
