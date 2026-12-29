import { ArrowUpRight, Download } from "lucide-react";
import Gallery from "../gallery";
import { pageMeta } from "../server";
import s from "../gallery.module.css";

/** 安装包仍为旧仓库发行版，不把未发布的新客户端标记为可下载。 */
export function generateMetadata() {
  return pageMeta("/download", "macOS 客户端下载", "下载 macOS 壁纸客户端，管理桌面壁纸和自动切换。");
}

/** 发布新品牌版本后，随安装包验证结果一起更新版本和下载链接。 */
export default function DownloadPage() {
  return <Gallery view="download">
    <section className={s.client}>
      <div className={s.product}>
        <img src="/yunyu-128.png" alt="" width={80} height={80} />
        <h1>云屿壁纸</h1>
        <p>为 Mac 的每一块屏幕，选一片喜欢的风景。</p>
        <a className={s.install} href="https://github.com/YunyuVv/wallpaper/releases/download/v1.2.4/wallpaper-1.2.4.dmg">
          <Download size={18} />下载旧版 1.2.4</a>
        <small>macOS · DMG · 4.8 MB</small>
        <a className={s.releases} href="https://github.com/YunyuVv/YunYuWallpaper/releases">新版发布动态 <ArrowUpRight size={15} /></a>
      </div>
      <div className={s.laptop} aria-hidden="true"><img src="/hills.jpg" alt="" /></div>
    </section>
  </Gallery>;
}
