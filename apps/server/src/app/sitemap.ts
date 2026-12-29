import type { MetadataRoute } from "next";
import { getDirectory, getPage, siteURL } from "./(web)/server";
import { wallpaperPath } from "./(web)/routes";

export const dynamic = "force-dynamic";

/** 从当前图库遍历已发布的桌面作品与非空目录，不收录搜索、收藏或后台。 */
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const site = await siteURL();
  const paths = new Set(["/", "/wallpapers", "/collections", "/download"]);
  for (const kind of ["categories", "collections", "wallpapers"] as const) {
    let cursor = "";
    do {
      const page = kind === "wallpapers" ? await getPage("", "", cursor, 50) : await getDirectory(kind, cursor);
      for (const item of page.items) paths.add(kind === "wallpapers" ? wallpaperPath(item.id) : "/" + kind + "/" + item.id);
      cursor = page.next_cursor ?? "";
    } while (cursor && paths.size < 50000);
  }
  return [...paths].slice(0, 50000).map(path => ({ url: site + path }));
}
