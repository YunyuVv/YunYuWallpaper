import Gallery from "../gallery";
import { getDirectory, pageMeta } from "../server";

/** 专题目录只展示后台已公开且包含桌面作品的分组。 */
export async function generateMetadata() {
  const groups = await getDirectory("collections");
  return pageMeta("/collections", "专题", "浏览云屿壁纸主题精选。", groups.items[0]?.cover_url);
}

/** 专题目录保留封面和作品数。 */
export default async function CollectionsPage() {
  return <Gallery view="collections" groups={await getDirectory("collections")} />;
}
