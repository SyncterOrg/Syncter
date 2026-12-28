import type { ComponentProps } from 'react';
import { articleCodeLabel } from '@/lib/codeLabel';
import { ArticleCode } from './ArticleCode';
import { Callout } from './ArticleCallout';

export const articleMdxComponents = {
  pre: (props: ComponentProps<'pre'>) => <ArticleCode {...props} label={articleCodeLabel(props.children)} />,
  Callout,
};
