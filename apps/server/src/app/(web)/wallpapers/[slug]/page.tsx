import Gallery from "../../gallery";
import { getWork, pageMeta } from "../../server";
import { wallpaperPath } from "../../routes";

/** 分享卡片使用可公开缓存的预览图，不依赖临时签名。 */
export async function generateMetadata({ params }: PageProps<"/wallpapers/[slug]">) {
  const item = await getWork((await params).slug);
  const preview = item.assets.find(a => a.role === "preview" || a.role === "video_cover");
  return pageMeta(wallpaperPath(item.id), item.title, item.description || item.category_name + " · 桌面壁纸预览与下载",
    preview?.url ?? item.thumbnail_url);
}

/** 由作品标识直接读详情，不依赖先前访问首页。 */
export default async function WallpaperPage({ params }: PageProps<"/wallpapers/[slug]">) {
  const detail = await getWork((await params).slug);
  return <Gallery key={detail.id} view="detail" detail={detail} />;
}
