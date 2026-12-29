import Gallery from "./gallery";
import { getHome, getWork, pageMeta } from "./server";

/** 首页卡片只展示公开缩略图。 */
export async function generateMetadata() {
  const home = await getHome();
  return pageMeta("/", "发现", "发现精选桌面壁纸，预览、收藏并按分辨率下载。",
    (home.featured[0] ?? home.latest.items[0])?.thumbnail_url);
}

/** 直接渲染首张推荐，同时保留独立作品入口。 */
export default async function WebHome() {
  const { featured, latest } = await getHome();
  const picks = [...new Map([...featured, ...latest.items].map(item => [item.id, item])).values()].slice(0, 6);
  return <Gallery view="home" picks={picks} detail={picks.length ? await getWork(picks[0].id) : undefined} />;
}
