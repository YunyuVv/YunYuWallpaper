import { z } from "zod";
import { ApiError, entryFields, list, publicUrl, summary, type Entry } from "./catalog.ts";
import type { CatalogStore, Statement } from "./database";
import { slug, target } from "./manifest.ts";

const page = { target, limit: z.coerce.number().int().min(1).max(50).default(20) };
const groupParams = z.strictObject({ ...page, cursor: z.string().regex(/^-?\d{1,10}:[a-z0-9-]{1,80}$/).optional() });
const itemParams = z.strictObject({ ...page, cursor: z.string().regex(/^-?\d{1,10}:\d{1,16}:[a-z0-9-]{1,80}$/).optional() });
const order = z.int().min(-2147483648).max(2147483647);

/** 分类和专题的公开封面均来自当前设备第一件可见作品。 */
type GroupRow = {
  slug: string; name: string; description: string | null; sort_order: number;
  thumbnail_key: string; n: number | string;
};

/** 先限定设备和可见性，再对分组计数、取封面。使用窗口函数避免逐个专题读库。 */
async function groups(db: CatalogStore, kind: "categories" | "collections",
  params: z.infer<typeof groupParams>, base: string, only?: string) {
  const collection = kind === "collections";
  const join = collection
    ? "JOIN collection_wallpapers m ON m.wallpaper_id=e.wallpaper_id JOIN collections g ON g.id=m.collection_id"
    : "JOIN categories g ON g.id=e.category_id";
  const sql: Statement = [`WITH ranked AS (
    SELECT g.slug,g.name,g.sort_order,${collection ? "g.description" : "NULL"} AS description,
      e.thumbnail_key,COUNT(*) OVER (PARTITION BY g.id) AS n,
      ROW_NUMBER() OVER (PARTITION BY g.id ORDER BY ${collection ? "m.sort_order," : ""}
        e.published_at_ms DESC,e.slug DESC) AS position_in_group
    FROM catalog_entries e ${join} WHERE e.target=? AND g.is_visible=1`, params.target];
  if (only) {
    sql[0] += " AND g.slug=?";
    sql.push(only);
  }
  if (params.cursor) {
    const [rank, id] = params.cursor.split(":");
    const n = order.parse(Number(rank));
    sql[0] += " AND (g.sort_order>? OR (g.sort_order=? AND g.slug>?))";
    sql.push(n, n, slug.parse(id));
  }
  sql[0] += ") SELECT * FROM ranked WHERE position_in_group=1 ORDER BY sort_order,slug LIMIT ?";
  sql.push(params.limit + 1);
  const rows = await db.query<GroupRow>(sql);
  const items = rows.slice(0, params.limit).map(row => ({
    id: row.slug, slug: row.slug, name: row.name, count: Number(row.n),
    cover_url: publicUrl(base, row.thumbnail_key), ...(collection ? { description: row.description } : {}),
  }));
  const last = rows[params.limit - 1];
  return { items, next_cursor: rows.length > params.limit ? last.sort_order + ":" + last.slug : null };
}

/** 两类目录都只展示有当前设备成品的分组，客户端使用 slug 继续查询。 */
export async function directory(db: CatalogStore, kind: "categories" | "collections", params: URLSearchParams, base: string) {
  return groups(db, kind, groupParams.parse(Object.fromEntries(params)), base);
}

/** 专题内先按人工顺序，再按发布时间和 slug 倒序，三列共同定位下一页。 */
async function members(db: CatalogStore, id: string, params: z.infer<typeof itemParams>, base: string) {
  const sql: Statement = [`SELECT ${entryFields},m.sort_order FROM catalog_entries e
    JOIN categories c ON c.id=e.category_id JOIN collection_wallpapers m ON m.wallpaper_id=e.wallpaper_id
    JOIN collections g ON g.id=m.collection_id
    WHERE g.slug=? AND g.is_visible=1 AND e.target=?`, id, params.target];
  if (params.cursor) {
    const [rank, ms, key] = params.cursor.split(":");
    const n = order.parse(Number(rank));
    const time = z.int().nonnegative().parse(Number(ms));
    sql[0] += ` AND (m.sort_order>? OR (m.sort_order=? AND
      (e.published_at_ms<? OR (e.published_at_ms=? AND e.slug<?))))`;
    sql.push(n, n, time, time, slug.parse(key));
  }
  sql[0] += " ORDER BY m.sort_order,e.published_at_ms DESC,e.slug DESC LIMIT ?";
  sql.push(params.limit + 1);
  const rows = await db.query<Entry & {sort_order: number}>(sql);
  const last = rows[params.limit - 1];
  return { items: rows.slice(0, params.limit).map(row => summary(row, base)),
    next_cursor: rows.length > params.limit ? [last.sort_order, last.published_at_ms, last.slug].join(":") : null };
}

/** 空专题、隐藏专题和不存在的专题统一返回 404，翻过末页时仍返回专题信息。 */
export async function collectionDetail(db: CatalogStore, id: string, params: URLSearchParams, base: string) {
  const key = slug.parse(id);
  const filters = itemParams.parse(Object.fromEntries(params));
  const [group, works] = await Promise.all([
    groups(db, "collections", { target: filters.target, limit: 1 }, base, key),
    members(db, key, filters, base),
  ]);
  if (!group.items.length) throw new ApiError(404, "未找到适用于该设备的专题");
  return { collection: group.items[0], ...works };
}

/** 只聚合列表元数据，按需请求详情。未设置精选时不自动推荐其他作品。 */
export async function home(db: CatalogStore, params: URLSearchParams, base: string) {
  const { target: device } = z.strictObject({ target }).parse(Object.fromEntries(params));
  const [featured, latest, categories, collections] = await Promise.all([
    members(db, "featured", { target: device, limit: 6 }, base),
    list(db, new URLSearchParams({ target: device, limit: "12" }), base),
    groups(db, "categories", { target: device, limit: 12 }, base),
    groups(db, "collections", { target: device, limit: 8 }, base),
  ]);
  return { featured: featured.items, latest, categories, collections };
}
