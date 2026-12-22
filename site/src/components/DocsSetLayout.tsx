import type { ReactNode } from 'react';
import { DocsShell } from '@/components/docs/DocsShell';
import { allDocEntries, docGroups, type DocSet } from '@/lib/source';

export function DocsSetLayout({ set, children }: { set: DocSet; children: ReactNode }) {
  return (
    <DocsShell set={set} groups={docGroups(set)} registry={allDocEntries()}>
      {children}
    </DocsShell>
  );
}
