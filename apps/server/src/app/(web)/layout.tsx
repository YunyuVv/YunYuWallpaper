import type { ReactNode } from "react";
import { BrowseProvider } from "./browse";

export const metadata = {
  title: "云屿壁纸",
  icons: { icon: { url: "/yunyu-32.png", sizes: "32x32", type: "image/png" }, apple: "/yunyu-128.png" },
  robots: { index: true, follow: true },
};

/** 仅访客路由共享浏览上下文和品牌图标，后台沿用独立布局。 */
export default function WebLayout({ children }: { children: ReactNode }) {
  return <BrowseProvider>{children}</BrowseProvider>;
}
