import { createFromSource } from 'fumadocs-core/search/server';
import { buildSearchIndex, combinedSource } from '@/lib/source';

export const dynamic = 'force-static';

const search = createFromSource(combinedSource, { buildIndex: buildSearchIndex });

export const GET = search.staticGET;
