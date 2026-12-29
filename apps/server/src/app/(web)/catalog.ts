import type { detail, summary, list } from "@/lib/catalog";
import type { home } from "@/lib/discovery";
import { origin } from "./source";

/** 直接复用公开查询的返回类型，服务端实现不会进入浏览器包。 */
export type Work = ReturnType<typeof summary>;
/** 桌面作品详情包含预览图和可下载规格。 */
export type Detail = Awaited<ReturnType<typeof detail>>;
/** 资源列表只在用户选择分辨率时参与下载。 */
export type Asset = Detail["assets"][number];
/** 首页聚合数据包含推荐、最新作品和分类。 */
export type Home = Awaited<ReturnType<typeof home>>;
/** 列表的游标仅在相同筛选条件下复用。 */
export type Page = Awaited<ReturnType<typeof list>>;

/** 默认直读本站公开接口。自定义图库由本站转发查询，避免依赖远端的跨域配置。 */
export async function read<T>(path: string, params: Record<string, string> = {}, signal?: AbortSignal): Promise<T> {
  const query = new URLSearchParams({ target: "desktop", ...params });
  const prefix = origin ? "/web-api/" : "/api/v1/";
  const response = await fetch(prefix + path + "?" + query, { signal, credentials: "omit", cache: "no-store" });
  if (!response.ok) throw new Error(response.status === 404 ? "壁纸已更新或下架" : "暂时无法连接图库");
  return response.json();
}

/** 按标识去重，保留后台精选和后续分页的原始次序。 */
export function distinct(items: Work[]) {
  const ids = new Set<string>();
  return items.filter(item => !ids.has(item.id) && ids.add(item.id));
}

/** 只保存展示摘要，排除详情中的临时签名地址。 */
export function snapshot(item: Work): Work {
  const { id, slug, title, category, category_name, dominant_color, source_type, target,
    published_at_ms, has_image, has_video, thumbnail_url } = item;
  return { id, slug, title, category, category_name, dominant_color, source_type, target,
    published_at_ms, has_image, has_video, thumbnail_url };
}

/** 下载使用后端刚核验过的地址，不复用可能已经失效的详情链接。 */
export async function download(id: string, asset: Asset) {
  const result = await read<{ url: string; filename: string }>("wallpapers/" + id + "/download", { sha256: asset.sha256 });
  const link = document.createElement("a");
  // 开发服务器会把 127.0.0.1 规范成 localhost。本地文件保持同源，浏览器才会遵循 download。
  const url = new URL(result.url);
  if (origin && (url.protocol !== "https:" || url.username || url.password)) throw new Error("下载地址无效");
  link.href = !origin && process.env.NODE_ENV === "development" && url.pathname.startsWith("/api/v1/local-assets/")
    ? url.pathname : result.url;
  link.download = result.filename;
  link.rel = "noreferrer";
  document.body.append(link);
  link.click();
  link.remove();
}

/** 将字节数换算为便于选择版本的文件大小。 */
export function size(bytes: number) {
  return bytes < 1048576 ? Math.ceil(bytes / 1024) + " KB" : (bytes / 1048576).toFixed(1) + " MB";
}
