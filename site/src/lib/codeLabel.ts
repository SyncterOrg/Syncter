import { isValidElement, type ComponentProps, type ReactNode } from 'react';

/* The label above a code block. The server finds it: in the browser, parts of
 * the code can still be on their way when the block is drawn. */

function textOf(node: ReactNode): string {
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(textOf).join('');
  if (!isValidElement<ComponentProps<'code'>>(node)) return '';
  // The highlighter gives the lines of the code as one piece of HTML. This is the text
  // between its tags: it is only compared with patterns, never shown or used as HTML.
  const html = node.props.dangerouslySetInnerHTML?.__html;
  return html ? String(html).split(/<[^>]+>/).join('') : textOf(node.props.children);
}

export function docsCodeLabel(code: ReactNode): string {
  const text = textOf(code).trim();
  const lines = text.split('\n');
  const first = lines[0].trim();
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

export function articleCodeLabel(code: ReactNode): string {
  const first = textOf(code).trim().split('\n')[0].trim();
  if (/^(syncter|\$ |# )/.test(first)) return 'Terminal';
  if (/^[{[]/.test(first)) return 'Synced documents';
  return 'Code';
}
