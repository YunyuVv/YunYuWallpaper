import type { MetadataRoute } from "next";
import { siteURL } from "./(web)/server";

export const dynamic = "force-dynamic";

/** 只向搜索引擎推荐公开页面，管理接口仍由各自的鉴权保护。 */
export default async function robots(): Promise<MetadataRoute.Robots> {
  return {
    rules: { userAgent: "*", allow: "/", disallow: ["/admin", "/api/", "/web-api/", "/favorites"] },
    sitemap: (await siteURL()) + "/sitemap.xml",
  };
}
