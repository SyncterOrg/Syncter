import { developerSource } from '@/lib/source';
import { DocsPageView } from '@/components/DocsPageView';

export default function Page({ params }: { params: Promise<{ slug?: string[] }> }) {
  return <DocsPageView source={developerSource} params={params} />;
}

export function generateStaticParams() {
  return developerSource.generateParams();
}

export async function generateMetadata({ params }: { params: Promise<{ slug?: string[] }> }) {
  const { slug } = await params;
  const page = developerSource.getPage(slug);
  return page ? { title: page.data.title, description: page.data.description } : {};
}
