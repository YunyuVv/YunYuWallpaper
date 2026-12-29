import Gallery from "../../gallery";
import { getCollection, pageMeta } from "../../server";

/** 专题名称和简介来自已发布分组。 */
export async function generateMetadata({ params }: PageProps<"/collections/[slug]">) {
  const { collection } = await getCollection((await params).slug);
  return pageMeta("/collections/" + collection.slug, collection.name,
    collection.description || collection.name + "壁纸专题", collection.cover_url);
}

/** 精选与普通专题共用独立地址和后台的排序。 */
export default async function CollectionPage({ params }: PageProps<"/collections/[slug]">) {
  const { collection, ...page } = await getCollection((await params).slug);
  return <Gallery key={collection.slug} view="collection" collection={collection.slug}
    title={collection.name} description={collection.description} initial={page} />;
}
