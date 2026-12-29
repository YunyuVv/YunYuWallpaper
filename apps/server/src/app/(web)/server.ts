import { cache } from "react";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { connection } from "next/server";
import { ApiError, detail, list } from "@/lib/catalog";
import { store } from "@/lib/database";
import { home, directory, collectionDetail } from "@/lib/discovery";
import { mediaBase } from "@/lib/http";
import type { Detail, Home, Page } from "./catalog";
import { validSlug } from "./routes";
import { origin } from "./source";

/** 站点地址只用于规范链接和分享卡片，不作为外部查询目标。 */
export const siteURL = cache(async () => {
  const request = await headers();
  const scheme = request.get("x-forwarded-proto") === "http" || process.env.NODE_ENV === "development" ? "http" : "https";
  return new URL(scheme + "://" + (request.get("host") || "localhost:16666")).origin;
});

/** 只在请求内复用数据库和展示域名，避免构建时或跨请求引用 D1 绑定。 */
const local = cache(async () => ({
  db: store(), base: mediaBase(new Request(await siteURL())),
}));

/** 外部模式只向配置的站点读取公开 JSON，不转发浏览器会话。 */
async function remote<T>(path: string, params: URLSearchParams): Promise<T> {
  const response = await fetch(origin + "/api/v1/" + path + "?" + params, {
    cache: "no-store", redirect: "error", signal: AbortSignal.timeout(15000),
  });
  if (response.status === 404) notFound();
  if (!response.ok) throw new Error("外部图库暂时不可用");
  return response.json();
}

/** 不存在、下架、隐藏和设备不符的资源共用 404，服务错误交给重试页。 */
async function visible<T>(id: string, query: () => Promise<T>) {
  if (!validSlug(id)) notFound();
  try { return await query(); }
  catch (error) {
    if (error instanceof ApiError && error.status === 404) notFound();
    throw error;
  }
}

/** 首页优先精选，最新列表用于补足推荐。 */
export const getHome = cache(async () => {
  await connection();
  const params = new URLSearchParams({ target: "desktop" });
  if (origin) return remote<Home>("home", params);
  const { db, base } = await local();
  return home(db, params, base);
});

/** 作品页与分享元数据共用一次查询，外部详情的临时成品地址也不得写入 HTML。 */
export const getWork = cache(async (id: string) => {
  await connection();
  return visible(id, async () => {
    const params = new URLSearchParams({ target: "desktop" });
    if (origin) {
      const item = await remote<Detail>("wallpapers/" + id, params);
      for (const a of item.assets) if (a.role === "image" || a.role === "video") a.url = "";
      return item;
    }
    const { db, base } = await local();
    return detail(db, id, params, base, false);
  });
});

/** 公开目录和网站地图使用同一套设备、排序与可见性规则。 */
export const getDirectory = cache(async (kind: "categories" | "collections", cursor = "") => {
  await connection();
  const params = new URLSearchParams({ target: "desktop", limit: "50", ...(cursor && { cursor }) });
  if (origin) return remote<Home["categories"]>(kind, params);
  const { db, base } = await local();
  return directory(db, kind, params, base);
});

/** 分类是否存在取决于可见作品，搜索无结果与分类已下架分别处理。 */
export const getPage = cache(async (category = "", q = "", cursor = "", limit = 12) => {
  await connection();
  if (category && !validSlug(category)) notFound();
  const params = new URLSearchParams({ target: "desktop", limit: String(limit), ...(category && { category }),
    ...(q && { q }), ...(cursor && { cursor }) });
  if (origin) return remote<Page>("wallpapers", params);
  const { db, base } = await local();
  return list(db, params, base);
});

/** 即使分类不在目录首批中，也能凭独立地址访问。 */
export const getCategory = cache(async (id: string) => {
  const page = await getPage(id);
  if (!page.items.length) notFound();
  return page;
});

/** 专题页沿用后台排序及三段游标。 */
export const getCollection = cache(async (id: string) => {
  await connection();
  return visible(id, async () => {
    const params = new URLSearchParams({ target: "desktop", limit: "12" });
    if (origin) return remote<Awaited<ReturnType<typeof collectionDetail>>>("collections/" + id, params);
    const { db, base } = await local();
    return collectionDetail(db, id, params, base);
  });
});

/** 生成公开页面的标题、规范地址及社交卡片，搜索结果不重复收录。 */
export async function pageMeta(path: string, name: string, description: string, image?: string, index = true): Promise<Metadata> {
  const url = new URL(path, await siteURL()).href;
  const title = name + " · 云屿壁纸";
  const images = image ? [image] : undefined;
  return { title, description, alternates: { canonical: url }, robots: { index, follow: true },
    openGraph: { title, description, type: "website", siteName: "云屿壁纸", locale: "zh_CN", url, images },
    twitter: { card: "summary_large_image", title, description, images } };
}
