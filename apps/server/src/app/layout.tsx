import type { ReactNode } from "react";

export const metadata = { title: "云屿壁纸 · 管理后台", robots: { index: false, follow: false } };

/** 前台与管理界面统一使用简体中文，首页单独声明标题和抓取策略。 */
export default function Layout({ children }: { children: ReactNode }) {
  return <html lang="zh-CN"><body>{children}</body></html>;
}
