import type { ReactNode } from 'react';
import { DocsSetLayout } from '@/components/DocsSetLayout';

export default function Layout({ children }: { children: ReactNode }) {
  return <DocsSetLayout set="developer">{children}</DocsSetLayout>;
}
