import { ArrowUpRight, Download } from "lucide-react";
import { latest } from "../../../../../../version/version.json";
import Gallery from "../gallery";
import { pageMeta } from "../server";
import s from "../gallery.module.css";

/** 提供 macOS 客户端下载页的标题和搜索摘要。 */
export function generateMetadata() {
  return pageMeta("/download", "macOS 客户端下载", "下载 macOS 壁纸客户端，管理桌面壁纸和自动切换。");
}

/** 构建时读取已发布的 Mac 清单，按钮和文件大小始终对应同一个安装包。 */
export default function DownloadPage() {
  return <Gallery view="download">
    <section className={s.client}>
      <div className={s.product}>
        <img src="/yunyu-128.png" alt="" width={80} height={80} />
        <h1>云屿壁纸</h1>
        <p>为 Mac 的每一块屏幕，选一片喜欢的风景。</p>
        <a className={s.install} href={latest.download_url}>
          <Download size={18} />下载 Mac 版 {latest.version}</a>
        <small>macOS 26.2 及以上 · DMG · {(latest.size_bytes / 1_000_000).toFixed(1)} MB</small>
        <a className={s.releases} href="https://github.com/YunyuVv/YunYuWallpaper/releases">版本记录 <ArrowUpRight size={15} /></a>
      </div>
      <div className={s.laptop} aria-hidden="true"><img src="/hills.jpg" alt="" /></div>
    </section>
  </Gallery>;
}
