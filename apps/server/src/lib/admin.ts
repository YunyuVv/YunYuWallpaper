import { z } from "zod";
import { ApiError, addTarget, addVideoPreview, assetUrl, publish, retireAssets } from "./catalog.ts";
import type { CatalogStore, Statement } from "./database";
import { asset, manifest, slug, target, targetImages, type Manifest } from "./manifest.ts";

const kinds = z.enum(["categories", "tags", "collections"]);
const status = z.enum(["draft", "published", "archived"]);
const links = { tags: z.array(slug).max(20), collections: z.array(slug).max(20) };
const version = { db_id: z.int().positive(), updated_at_ms: z.int().nonnegative() };
const organize = z.strictObject({ action: z.literal("organize"), id: slug, ...version, ...links, category: slug.optional() });
export const mutation = z.discriminatedUnion("action", [
  organize,
  targetImages.safeExtend({ action: z.literal("addTarget"), id: slug, ...version }),
  z.strictObject({ action: z.literal("checkImages"), hashes: z.array(z.string().regex(/^[a-f0-9]{64}$/)).min(1).max(80) }),
  z.strictObject({ action: z.literal("changeStatus"), id: slug, status: z.enum(["published", "archived"]), version: z.strictObject(version).optional() }),
  z.strictObject({ action: z.literal("create"), item: manifest, status: z.enum(["published", "draft"]), ...links }),
  z.strictObject({ action: z.literal("replace"), item: manifest, status, ...links, ...version }),
  z.strictObject({ action: z.literal("delete"), id: slug, ...version }),
  z.strictObject({ action: z.literal("edit"), id: slug, version: z.strictObject(version).optional(), status, ...links,
    title: manifest.shape.title, category: slug, description: manifest.shape.description,
    source_type: manifest.shape.source_type, attribution: manifest.shape.attribution, source_url: manifest.shape.source_url }),
  z.strictObject({ action: z.literal("saveGroup"), kind: kinds, id: slug, createOnly: z.boolean().optional(), name: manifest.shape.category.shape.name,
    visible: z.boolean(), order: z.int().min(-99999).max(99999), description: manifest.shape.description }),
  z.strictObject({ action: z.literal("removeGroup"), kind: kinds, id: slug }),
]);

/** 补片只开放给登录的网页后台，不改变 Agent 写入协议。 */
const webMutation = z.union([mutation, z.strictObject({
  action: z.literal("addVideoPreview"), id: slug, ...version,
  video_sha256: z.string().regex(/^[0-9a-f]{64}$/),
  preview: asset.refine(a => a.target === "desktop" && a.role === "video_preview" && a.variant === "p720" &&
    a.mime_type === "video/mp4" && a.video_codec === "avc" && a.size_bytes <= 2 * 1024 * 1024 &&
    Math.max(a.width, a.height) <= 1280 && Math.min(a.width, a.height) <= 720 &&
    a.duration_ms !== undefined && a.duration_ms <= 6100, "仅支持轻量静音视频预览片"),
})]);

/** 受限表名与反向关联均由服务端指定。 */
export type Kind = z.infer<typeof kinds>;
const usage = {
  categories: ["wallpapers", "category_id"],
  tags: ["wallpaper_tags", "tag_id"],
  collections: ["collection_wallpapers", "collection_id"],
} as const;

/** 同步勾选项，保留已选专题中的作品排序。 */
function relations(workSlug: string, data: { tags: string[]; collections: string[] }): Statement[] {
  const statements: Statement[] = [];
  for (const kind of ["tags", "collections"] as const) {
    const [table, column] = usage[kind];
    const slugs = [...new Set(data[kind])];
    const keep = slugs.length
      ? ` AND ${column} NOT IN (SELECT id FROM ${kind} WHERE slug IN (${slugs.map(() => "?").join(",")}))`
      : "";
    statements.push([`DELETE FROM ${table} WHERE wallpaper_id=(SELECT id FROM wallpapers WHERE slug=?)` + keep,
      workSlug, ...slugs]);
    for (const ref of slugs) {
      // 不存在的分组触发 NOT NULL，整个批次回滚，不静默丢弃勾选项。
      statements.push([`INSERT INTO ${table}(wallpaper_id,${column})
        VALUES((SELECT id FROM wallpapers WHERE slug=?),(SELECT id FROM ${kind} WHERE slug=?))
        ON CONFLICT DO NOTHING`, workSlug, ref]);
    }
  }
  return statements;
}

/** 批量整理逐件提交，只改指定分类并追加关联，任何无效引用都回滚当前作品。 */
async function organizeWork(db: CatalogStore, data: z.infer<typeof organize>) {
  if (!data.category && !data.tags.length && !data.collections.length) throw new ApiError(400, "请选择要调整的内容");
  const [work] = await db.query<{ status: string; category: string }>([
    "SELECT w.status,c.slug AS category FROM wallpapers w JOIN categories c ON w.category_id=c.id " +
    "WHERE w.id=? AND w.slug=? AND w.updated_at_ms=?", data.db_id, data.id, data.updated_at_ms]);
  if (!work) throw new ApiError(409, "作品已变化，请刷新后重新选择");
  const category = data.category ?? work.category;
  const visible = work.status === "published" && category !== work.category;
  // 事务内再次检查版本与分类可见性，冲突触发非空约束，避免关联写入过期作品。
  const statements: Statement[] = [[`UPDATE wallpapers SET
    category_id=(SELECT id FROM categories WHERE slug=?${visible ? " AND is_visible=1" : ""}),
    updated_at_ms=CASE WHEN updated_at_ms=? THEN CAST(? AS BIGINT) ELSE NULL END WHERE id=? AND slug=?`,
    category, data.updated_at_ms, Math.max(Date.now(), data.updated_at_ms + 1), data.db_id, data.id]];
  for (const kind of ["tags", "collections"] as const) {
    const refs = [...new Set(data[kind])];
    if (!refs.length) continue;
    const [table, column] = usage[kind];
    const current = await db.query<{slug: string}>([`SELECT g.slug FROM ${table} r JOIN ${kind} g ON g.id=r.${column}
      WHERE r.wallpaper_id=?`, data.db_id]);
    if (new Set([...current.map(row => row.slug), ...refs]).size > 20) throw new ApiError(409, "每件作品最多关联 20 个标签和 20 个专题");
    for (const ref of refs) {
      statements.push([`INSERT INTO ${table}(wallpaper_id,${column})
        VALUES((SELECT id FROM wallpapers WHERE id=? AND slug=?),(SELECT id FROM ${kind} WHERE slug=?))
        ON CONFLICT DO NOTHING`, data.db_id, data.id, ref]);
    }
  }
  try {
    if (statements.length === 1) {
      const [sql, ...args] = statements[0];
      const result = await db.query([sql + " RETURNING id", ...args]);
      if (!result.length) throw new ApiError(409, "作品已移除，请刷新");
    } else {
      await db.batch(statements);
    }
  } catch (error) {
    if (error instanceof Error && /not[- ]null constraint/i.test(error.message + " " + String(error.cause)))
      throw new ApiError(409, "作品或分组已变化，请检查分类可见性并刷新");
    throw error;
  }
  return { id: data.id };
}

/** 创建作品核对完整清单，日常编辑只更新资料和关联，避免误删其他终端文件。 */
export async function changeLibrary(db: CatalogStore, raw: unknown) {
  const data = webMutation.parse(raw);
  if (data.action === "addVideoPreview") return addVideoPreview(db, data);
  if (data.action === "addTarget") return addTarget(db, data);
  if (data.action === "organize") return organizeWork(db, data);
  if (data.action === "checkImages") {
    // 预检只读摘要索引，不触及对象存储。旧库与并发上传仍由上传和创建时的检查兜底。
    const hashes = [...new Set(data.hashes)];
    const rows = await db.query<{sha256: string; id: string; title: string}>([
      "SELECT original_sha256 AS sha256,slug AS id,title FROM wallpapers WHERE original_sha256 IN (" +
      hashes.map(() => "?").join(",") + ")", ...hashes]);
    return { matches: rows };
  }
  // 列表快捷操作只改状态。条件与写入在同一条语句中，旧页面不能下架草稿或发布隐藏分类。
  if (data.action === "changeStatus") {
    const now = Date.now();
    const publishNow = data.status === "published";
    const guard = publishNow
      ? "status IN ('draft','archived') AND category_id IN (SELECT id FROM categories WHERE is_visible=1)"
      : "status='published'";
    const rows = await db.query(["UPDATE wallpapers SET status=?,updated_at_ms=CASE WHEN updated_at_ms>=? THEN updated_at_ms+1 ELSE ? END," +
      "published_at_ms=COALESCE(published_at_ms,?) WHERE slug=? AND " + guard +
      (data.version ? " AND id=? AND updated_at_ms=?" : "") + " RETURNING id",
      data.status, now, now, publishNow ? now : null, data.id,
      ...(data.version ? [data.version.db_id, data.version.updated_at_ms] : [])]);
    if (!rows.length) throw new ApiError(409, "请刷新并检查作品状态和分类可见性");
    return { id: data.id, status: data.status };
  }
  if (data.action === "delete") {
    const [work] = await db.query(["SELECT id FROM wallpapers WHERE slug=? AND id=? AND updated_at_ms=? " +
      "AND status<>'published' AND NOT EXISTS (SELECT 1 FROM wallpaper_assets WHERE wallpaper_id=? " +
      "AND role NOT IN ('thumbnail','preview','image'))", data.id, data.db_id, data.updated_at_ms, data.db_id]);
    if (!work) throw new ApiError(409, "仅可删除未发布的静态作品，请刷新后确认");
    await db.batch([retireAssets(data.id, Date.now()),
      ["DELETE FROM wallpapers WHERE slug=? AND id=? AND updated_at_ms=? AND status<>'published'",
        data.id, data.db_id, data.updated_at_ms],
      ["DELETE FROM retired_assets WHERE object_key IN (SELECT object_key FROM wallpaper_assets WHERE wallpaper_id=?)", data.db_id]]);
    if ((await db.query(["SELECT id FROM wallpapers WHERE id=?", data.db_id])).length)
      throw new ApiError(409, "作品已变化，请刷新后确认");
    return { id: data.id };
  }
  if (data.action === "create" || data.action === "replace" || data.action === "edit") {
    const isNew = data.action === "create";
    const id = data.action !== "edit" ? data.item.slug : data.id;
    const category = data.action !== "edit" ? data.item.category.slug : data.category;
    const [group] = await db.query<{is_visible: number}>(["SELECT is_visible FROM categories WHERE slug=?", category]);
    if (!group) throw new ApiError(409, "请选择已有分类");
    const [exists] = await db.query<{ status: string; category: string }>(
      ["SELECT w.status,c.slug AS category FROM wallpapers w JOIN categories c ON w.category_id=c.id WHERE w.slug=?", id]);
    if (!group.is_visible && data.status === "published" &&
        !(exists?.status === "published" && exists.category === category)) {
      throw new ApiError(409, "请先显示分类或选择其他分类");
    }
    if (isNew && exists) throw new ApiError(409, "作品已存在，请刷新查看");
    if (!isNew && !exists) throw new ApiError(404, "作品不存在");
    const sync = relations(id, data);
    if (data.action === "replace") return publish(db, data.item, { status: data.status, relations: sync,
      replace: { db_id: data.db_id, updated_at_ms: data.updated_at_ms } });
    if (isNew) return publish(db, data.item, { status: data.status, relations: sync });
    const now = Date.now();
    // Agent 编辑在同一事务内检查版本，冲突时触发非空约束并回滚关联写入。
    const title = data.version ? "CASE WHEN id=? AND updated_at_ms=? THEN ? ELSE NULL END" : "?";
    try {
      await db.batch([[`UPDATE wallpapers SET title=${title},category_id=(SELECT id FROM categories WHERE slug=?),
      description=?,source_type=?,attribution=?,source_url=?,status=?,updated_at_ms=CASE WHEN updated_at_ms>=? THEN updated_at_ms+1 ELSE ? END,
      published_at_ms=COALESCE(published_at_ms,?) WHERE slug=?`,
      ...(data.version ? [data.version.db_id, data.version.updated_at_ms] : []),
      data.title, category, data.description ?? null, data.source_type, data.attribution ?? null,
      data.source_url ?? null, data.status, now, now, data.status === "published" ? now : null, id], ...sync]);
    } catch (error) {
      if (data.version && error instanceof Error && /not[- ]null constraint/i.test(error.message + " " + String(error.cause)))
        throw new ApiError(409, "作品或分组已变化，请刷新");
      throw error;
    }
    return { id, status: data.status };
  }
  const { kind, id } = data;
  if (data.action === "removeGroup") {
    const [table, column] = usage[kind];
    const removed = await db.query([`DELETE FROM ${kind} WHERE slug=? AND NOT EXISTS
      (SELECT 1 FROM ${table} WHERE ${column}=${kind}.id) RETURNING id`, id]);
    if (!removed.length) throw new ApiError(409, "分组仍有关联作品或已移除");
  } else {
    const fields = ["name"];
    const values: Statement[number][] = [data.name];
    if (kind !== "tags") {
      fields.push("sort_order", "is_visible");
      values.push(data.order, Number(data.visible));
    }
    if (kind === "collections") {
      fields.push("description");
      values.push(data.description ?? null);
    }
    const insert = `INSERT INTO ${kind}(slug,${fields}) VALUES(?,${fields.map(() => "?")})`;
    if (data.createOnly) {
      // 多个窗口同时新建精选时，仅第一个成功，避免改写已存在的专题资料。
      const created = await db.query([insert + " ON CONFLICT(slug) DO NOTHING RETURNING id", id, ...values]);
      if (!created.length) throw new ApiError(409, "分组已存在，请刷新后编辑");
    } else {
      await db.batch([[`${insert} ON CONFLICT(slug) DO UPDATE SET ${fields.map(field => field + "=excluded." + field)}`,
        id, ...values]]);
    }
  }
  return { id };
}

/** 后台分组的引用数包含未发布作品。 */
export type Group = { db_id: number; id: string; slug: string; name: string; sort_order: number; is_visible: number;
  description?: string; used: number };

/** 仅返回已登记规格的访问地址，原图下载使用短期签名。 */
type Media = Manifest["assets"][number] & { url: string };
/** 所有设备共用的作品信息。 */
export type Work = { db_id: number; id: string; title: string; category: string; description: string | null; updated_at_ms: number;
  dominant_color: string | null; source_type: Manifest["source_type"]; attribution: string | null;
  source_url: string | null; status: z.infer<typeof status>; tags: string[]; collections: string[]; assets: Media[] };

/** 只有已验证的枚举值用于表名，搜索文字及分页参数均独立绑定。 */
export async function library(db: CatalogStore, params: URLSearchParams, base: string | null) {
  const filters = z.strictObject({ id: slug.optional(), status: status.optional(), q: z.string().max(160).optional(),
    type: z.enum(["image", "video"]).optional(), target: target.optional(),
    category: slug.optional(), page: z.coerce.number().int().min(1).max(100000).default(1) }).parse(Object.fromEntries(params));
  const query: Statement = [" FROM wallpapers w JOIN categories c ON w.category_id=c.id WHERE 1=1"];
  if (filters.id) { query[0] += " AND w.slug=?"; query.push(filters.id); }
  // #编号走主键等值查询，普通数字仍可作为壁纸标题搜索。
  if (filters.q && /^#[1-9]\d*$/.test(filters.q)) {
    query[0] += " AND w.id=?";
    query.push(z.int().positive().parse(Number(filters.q.slice(1))));
  } else if (filters.q) {
    query[0] += " AND LOWER(w.title) LIKE LOWER(?) ESCAPE '!'";
    query.push("%" + filters.q.replace(/[!%_]/g, "!$&") + "%");
  }
  if (filters.status) { query[0] += " AND w.status=?"; query.push(filters.status); }
  if (filters.category) { query[0] += " AND c.slug=?"; query.push(filters.category); }
  // 两个条件必须命中同一个成品，不能把桌面视频和手机图片拼成手机视频。
  if (filters.type || filters.target) {
    query[0] += " AND EXISTS (SELECT 1 FROM wallpaper_assets a WHERE a.wallpaper_id=w.id AND a.role IN ('image','video')";
    if (filters.type) { query[0] += " AND a.role=?"; query.push(filters.type); }
    if (filters.target) { query[0] += " AND a.target=?"; query.push(filters.target); }
    query[0] += ")";
  }
  const [where, ...args] = query;
  const size = 24;
  /** 分组表较小，直接按运营排序查询引用数。 */
  async function groups(kind: Kind) {
    const [table, column] = usage[kind];
    const order = kind === "tags" ? "0 AS sort_order,1 AS is_visible," : "g.sort_order,g.is_visible,";
    const rows = await db.query<Group>([`SELECT g.id AS db_id,g.slug AS id,g.slug,g.name,
      ${kind === "collections" ? "g.description," : ""}${order}(SELECT COUNT(*) FROM ${table} r
      WHERE r.${column}=g.id) AS used FROM ${kind} g ORDER BY sort_order,name,id`]);
    return rows.map(row => ({ ...row, db_id: Number(row.db_id), used: Number(row.used) }));
  }
  const [categories, tags, collections, counts, [matched], rows] = await Promise.all([
    groups("categories"), groups("tags"), groups("collections"),
    db.query<{status: Work["status"]; n: number}>(["SELECT status,COUNT(*) AS n FROM wallpapers GROUP BY status"]),
    db.query<{n:number}>(["SELECT COUNT(*) AS n" + where, ...args]),
    db.query<Work>([`SELECT w.id AS db_id,w.slug AS id,w.title,w.description,w.source_type,w.attribution,w.source_url,w.dominant_color,
      w.status,w.updated_at_ms,c.slug AS category` + where + " ORDER BY w.updated_at_ms DESC,w.id DESC LIMIT ? OFFSET ?",
      ...args, size, (filters.page - 1) * size]),
  ]);
  const stats = { draft: 0, archived: 0, published: 0, total: 0 };
  for (const row of counts) { stats[row.status] = Number(row.n); stats.total += Number(row.n); }
  // 兼容已有网页接口的字符串 id，关联查询和后台显示使用独立的数字编号。
  const works = new Map<number, Work>(rows.map(row => [Number(row.db_id), {
    ...row, db_id: Number(row.db_id), updated_at_ms: Number(row.updated_at_ms), tags: [], collections: [], assets: [],
  }]));
  if (rows.length) {
    const ids = [...works.keys()];
    const condition = " WHERE wallpaper_id IN (" + ids.map(() => "?") + ")";
    const [assets, tagRows, memberships] = await Promise.all([
      db.query<Media & {wallpaper_id:string | number; object_key:string}>(["SELECT wallpaper_id,object_key,target,role,variant," +
        "width,height,mime_type,size_bytes,sha256,duration_ms,video_codec,frame_rate FROM wallpaper_assets" +
        condition + " ORDER BY target,role,width DESC,height DESC,variant", ...ids]),
      db.query<{wallpaper_id:string | number; tag_id:string}>([
        "SELECT wallpaper_id,t.slug AS tag_id FROM wallpaper_tags r JOIN tags t ON t.id=r.tag_id" + condition, ...ids]),
      db.query<{wallpaper_id:string | number; collection_id:string}>([
        "SELECT wallpaper_id,c.slug AS collection_id FROM collection_wallpapers r JOIN collections c ON c.id=r.collection_id" +
        condition, ...ids]),
    ]);
    for (const {wallpaper_id, object_key, ...a} of assets) {
      works.get(Number(wallpaper_id))!.assets.push({ ...a, size_bytes: Number(a.size_bytes),
        duration_ms: Number(a.duration_ms) || undefined, url: base ? await assetUrl(base, object_key, a.role) : "" });
    }
    for (const row of tagRows) works.get(Number(row.wallpaper_id))!.tags.push(row.tag_id);
    for (const row of memberships) works.get(Number(row.wallpaper_id))!.collections.push(row.collection_id);
  }
  return { items: [...works.values()], categories, tags, collections, stats, matched: Number(matched.n),
    pages: Math.ceil(Number(matched.n) / size), media: base ?? "", singleBucket: Boolean(process.env.R2_BUCKET),
    database: process.env.DATABASE_URL ? "PostgreSQL" : process.env.NODE_ENV === "development" ? "本地 SQLite（D1 模拟）" : "Cloudflare D1" };
}

/** 前端直接复用查询结果类型，避免重复声明响应结构。 */
export type Library = Awaited<ReturnType<typeof library>>;
