import Gallery from "../gallery";

export const metadata = { title: "我的收藏 · 云屿壁纸", robots: { index: false, follow: false } };

/** 收藏内容由当前浏览器读取，不生成公共索引。 */
export default function FavoritesPage() {
  return <Gallery view="saved" />;
}
