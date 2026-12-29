import Gallery from "../gallery";
import { getDirectory, getPage, pageMeta } from "../server";

/** 搜索结果归入壁纸库主地址。 */
export async function generateMetadata({ searchParams }: PageProps<"/wallpapers">) {
  return pageMeta("/wallpapers", "壁纸库", "按分类和关键词浏览高清桌面壁纸。", undefined, !(await searchParams).q);
}

/** 网格和分类并发加载，首屏链接可直接用于浏览和分享。 */
export default async function LibraryPage({ searchParams }: PageProps<"/wallpapers">) {
  const { q } = await searchParams;
  const query = typeof q === "string" ? q.trim().slice(0, 80) : "";
  const [page, groups] = await Promise.all([getPage("", query), getDirectory("categories")]);
  return <Gallery key={query} view="library" initial={page} groups={groups} query={query} />;
}
