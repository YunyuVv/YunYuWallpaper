import Link from "next/link";
import s from "./gallery.module.css";

export const metadata = { title: "内容不存在 · 云屿壁纸", robots: { index: false, follow: false } };

/** 隐藏、删除和无效地址都回到同一公开入口。 */
export default function MissingPage() {
  return <main className={s.site}><section className={s.message}>
    <img src="/yunyu-128.png" width={64} height={64} alt="" />
    <h1>内容不存在或已下架</h1><Link href="/wallpapers">返回壁纸库</Link>
  </section></main>;
}
