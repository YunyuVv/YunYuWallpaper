import { z } from "zod";
import type { CatalogStore, Statement } from "./database";
import { assetKey, originalKey, slug, target, type Manifest } from "./manifest.ts";

/** 只把预期的业务错误返回给调用方。 */
export class ApiError extends Error {
  status: number;
  /** 保留 HTTP 状态，避免对外暴露驱动异常。 */
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

/** 同一 slug 的清单代表全部设备，重新发布时保留作品创建时间和首次发布时间。 */
export async function publish(db: CatalogStore, item: Manifest) {
  const files = [
    { key: originalKey(item.slug), privateFile: true, file: item.original },
    ...item.assets.map(file => ({ key: assetKey(item.slug, file), privateFile: false, file })),
  ];
  for (const { key, privateFile, file } of files) {
    const info = await db.head(privateFile, key);
    if (!info || info.size !== file.size_bytes || info.mime !== file.mime_type || info.sha256 !== file.sha256) {
      throw new ApiError(409, "对象不存在或元数据不符，拒绝发布");
    }
  }

  const now = Date.now();
  const id = item.slug;
  const statements: Statement[] = [
    ["INSERT INTO categories(id,slug,name) VALUES(?,?,?) ON CONFLICT(slug) DO NOTHING",
      item.category.slug, item.category.slug, item.category.name],
    [`INSERT INTO wallpapers(id,slug,category_id,title,description,dominant_color,source_type,attribution,
       source_url,status,created_at_ms,updated_at_ms,published_at_ms)
       VALUES(?,?,(SELECT id FROM categories WHERE slug=?),?,?,?,?,?,?,'published',?,?,?)
       ON CONFLICT(id) DO UPDATE SET category_id=excluded.category_id,title=excluded.title,
         description=excluded.description,dominant_color=excluded.dominant_color,source_type=excluded.source_type,
         attribution=excluded.attribution,source_url=excluded.source_url,status='published',
         updated_at_ms=excluded.updated_at_ms,published_at_ms=COALESCE(wallpapers.published_at_ms,excluded.published_at_ms)`,
      id, id, item.category.slug, item.title, item.description ?? null, item.dominant_color ?? null,
      item.source_type, item.attribution ?? null, item.source_url ?? null, now, now, now],
    ["DELETE FROM wallpaper_assets WHERE wallpaper_id=?", id],
  ];
  for (const a of item.assets) {
    statements.push([`INSERT INTO wallpaper_assets(id,wallpaper_id,target,role,variant,object_key,mime_type,
      width,height,size_bytes,sha256,duration_ms,video_codec,frame_rate,created_at_ms)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      [id, a.target, a.role, a.variant].join("/"), id, a.target, a.role, a.variant, assetKey(id, a),
      a.mime_type, a.width, a.height, a.size_bytes, a.sha256, a.duration_ms ?? null,
      a.video_codec ?? null, a.frame_rate ?? null, now]);
  }
  await db.batch(statements);
  return { id, status: "published", asset_count: item.assets.length };
}

/** 列表和详情只接受可公开的设备与作品标识。 */
const listParams = z.strictObject({
  target,
  category: slug.optional(),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.string().regex(/^\d{1,16}:[a-z0-9-]{1,80}$/).optional(),
});

/** 两种驱动对 bigint 的读取类型不同，统一返回毫秒数和布尔标记。 */
type Entry = {
  id: string; slug: string; title: string; category: string; category_name: string;
  dominant_color: string | null; source_type: string; published_at_ms: string | number;
  thumbnail_key: string; target: string; has_image: number; has_video: number;
};

const fields = `e.wallpaper_id AS id, e.slug, e.title, c.slug AS category, c.name AS category_name,
  e.dominant_color, e.source_type, e.published_at_ms, e.target, e.thumbnail_key, e.has_image, e.has_video`;

/** 仅通过公开域名输出已登记的公开对象，不接受自定义地址、私有前缀和路径跳转。 */
function publicUrl(base: string, key: string) {
  if (!/^wallpapers\/[a-z0-9/-]+\.[a-z0-9]+$/.test(key)) throw new Error("无效的分发对象键");
  return `${base}/${key}`;
}

/** 剥离内部存储字段，保持列表与详情的公共字段一致。 */
function summary(row: Entry, base: string) {
  return {
    id: row.id, slug: row.slug, title: row.title, category: row.category, category_name: row.category_name,
    dominant_color: row.dominant_color, source_type: row.source_type, target: row.target,
    published_at_ms: Number(row.published_at_ms), has_image: !!row.has_image,
    has_video: !!row.has_video, thumbnail_url: publicUrl(base, row.thumbnail_key),
  };
}

/** 用发布时间和 ID 双游标翻页，发布时间相同也不会漏掉作品。 */
export async function list(db: CatalogStore, params: URLSearchParams, base: string) {
  const { target, category, limit, cursor } = listParams.parse(Object.fromEntries(params));
  const query: Statement = [`SELECT ${fields} FROM catalog_entries e
    JOIN categories c ON c.id=e.category_id WHERE e.target=?`, target];
  if (category) {
    query[0] += " AND c.slug=?";
    query.push(category);
  }
  if (cursor) {
    const [ms, id] = cursor.split(":");
    const time = z.int().nonnegative().parse(Number(ms));
    query[0] += " AND (e.published_at_ms < ? OR (e.published_at_ms = ? AND e.wallpaper_id < ?))";
    query.push(time, time, id);
  }
  query[0] += " ORDER BY e.published_at_ms DESC, e.wallpaper_id DESC LIMIT ?";
  query.push(limit + 1);
  const rows = await db.query<Entry>(query);
  const items = rows.slice(0, limit).map(row => summary(row, base));
  const last = items.at(-1);
  return { items, next_cursor: last && rows.length > limit ? `${last.published_at_ms}:${last.id}` : null };
}

/** 详情与资源同一次查询，避免下架或重新发布时返回不同版本的内容。 */
export async function detail(db: CatalogStore, id: string, params: URLSearchParams, base: string) {
  const device = target.parse(params.get("target"));
  const rows = await db.query<Entry & {
    description: string | null; attribution: string | null; source_url: string | null;
    role: string; variant: string; object_key: string; mime_type: string; width: number; height: number;
    size_bytes: string | number; sha256: string; duration_ms: string | number | null;
    video_codec: string | null; frame_rate: number | null;
  }>([`SELECT ${fields}, w.description, w.attribution, w.source_url, a.role, a.variant, a.object_key,
    a.mime_type, a.width, a.height, a.size_bytes, a.sha256, a.duration_ms, a.video_codec, a.frame_rate
    FROM catalog_entries e JOIN categories c ON c.id=e.category_id JOIN wallpapers w ON w.id=e.wallpaper_id
    JOIN wallpaper_assets a ON a.wallpaper_id=e.wallpaper_id AND a.target=e.target
    WHERE e.wallpaper_id=? AND e.target=? ORDER BY a.role, a.variant`, slug.parse(id), device]);
  if (!rows.length) throw new ApiError(404, "未找到适用于该设备的壁纸");
  const assets = rows.map(a => ({
    role: a.role, variant: a.variant, url: publicUrl(base, a.object_key), mime_type: a.mime_type,
    width: a.width, height: a.height, size_bytes: Number(a.size_bytes), sha256: a.sha256,
    duration_ms: a.duration_ms === null ? null : Number(a.duration_ms), video_codec: a.video_codec,
    frame_rate: a.frame_rate,
  }));
  const a = rows[0];
  return { ...summary(a, base),
    description: a.description, attribution: a.attribution, source_url: a.source_url, assets };
}
