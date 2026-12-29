import Gallery from "../../gallery";
import { getCategory, getDirectory, getPage, pageMeta } from "../../server";

/** 分类链接使用公开分类名和第一张封面。 */
export async function generateMetadata({ params, searchParams }: PageProps<"/categories/[slug]">) {
  const { slug } = await params;
  const item = (await getCategory(slug)).items[0];
  return pageMeta("/categories/" + slug, item.category_name, item.category_name + "桌面壁纸精选",
    item.thumbnail_url, !(await searchParams).q);
}

/** 分类可直接打开，关键词只筛选本分类。 */
export default async function CategoryPage({ params, searchParams }: PageProps<"/categories/[slug]">) {
  const { slug } = await params;
  const { q } = await searchParams;
  const query = typeof q === "string" ? q.trim().slice(0, 80) : "";
  const [first, groups] = await Promise.all([getCategory(slug), getDirectory("categories")]);
  return <Gallery key={slug + ":" + query} view="library" category={slug} title={first.items[0].category_name}
    initial={query ? await getPage(slug, query) : first} groups={groups} query={query} />;
}
