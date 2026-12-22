'use client';

import { useTheme } from 'next-themes';
import { Monitor, Moon, Sun } from 'lucide-react';

const ORDER = ['system', 'light', 'dark'] as const;
type ThemeChoice = (typeof ORDER)[number];

export function DocsThemeToggle({ className = '' }: { className?: string }) {
  const { theme, setTheme } = useTheme();

  const current: ThemeChoice = ORDER.includes(theme as ThemeChoice) ? (theme as ThemeChoice) : 'system';
  const next = ORDER[(ORDER.indexOf(current) + 1) % ORDER.length];
  const label = `Theme: ${current}. Switch to ${next}.`;
  const Icon = current === 'dark' ? Moon : current === 'light' ? Sun : Monitor;

  return (
    <button
      type="button"
      className={`docs-icon-btn docs-theme-toggle ${className}`}
      onClick={() => setTheme(next)}
      aria-label={label}
      title={label}
      data-theme-state={current}
    >
      <Icon aria-hidden width={18} height={18} strokeWidth={1.8} />
    </button>
  );
}
