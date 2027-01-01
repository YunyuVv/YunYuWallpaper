import { r2Client } from "./r2.ts";
import { z } from "zod";
import type { CatalogStore, Statement } from "./database";
import { extension, isPublicKey, assetKey, originalKey, slug, target, type targetImages, type Manifest } from "./manifest.ts";

/** 只把预期的业务错误返回给调用方。 */
export class ApiError extends Error {
  status: number;
  code?: string;
  /** 保留 HTTP 状态，避免对外暴露驱动异常。 */
  constructor(status: number, message: string, code?: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

/** 后台新建或以已有版本替换静态图，CLI 仍按完整清单发布。 */
type Submission = {
  status: "draft" | "published" | "archived"; relations: Statement[];
  replace?: { db_id: number; updated_at_ms: number };
};

/** 旧库只有私有对象键。首次图片写入从桶读取历史摘要，成功后直接查唯一索引。 */
export async function checkOriginal(db: CatalogStore, slug: string, hash: string) {
  const legacy = await db.query<{slug: string; original_key: string}>([
    `SELECT slug,original_key FROM wallpapers w WHERE original_sha256 IS NULL
      AND NOT EXISTS (SELECT 1 FROM wallpaper_assets a WHERE a.wallpaper_id=w.id AND a.role='video')`]);
  for (const row of legacy) {
    const info = await db.head(true, row.original_key);
    if (!info?.sha256 || !info.mime?.startsWith("image/")) continue;
    // 老库允许多件作品复用母版，保留全部历史记录，首条索引即可拦截新重复。
    if (row.slug !== slug && info.sha256 === hash) throw new ApiError(409, "图片已存在于「" + row.slug + "」", "duplicate_image");
    if ((await db.query(["SELECT id FROM wallpapers WHERE original_sha256=?", info.sha256])).length) continue;
    await db.query(["UPDATE wallpapers SET original_sha256=? WHERE slug=? AND original_key=? AND original_sha256 IS NULL",
      info.sha256, row.slug, row.original_key]);
  }
  const [other] = await db.query<{id: number; title: string}>([
    "SELECT id,title FROM wallpapers WHERE original_sha256=? AND slug<>?", hash, slug]);
  if (other) throw new ApiError(409, "图片已存在于 #" + other.id + "「" + other.title + "」", "duplicate_image");
}

/** 在同一事务登记可能失去引用的旧键，清理时再次确认确实已撤下。 */
export function retireAssets(slug: string, now: number): Statement {
  return [`INSERT INTO retired_assets(object_key,retired_at_ms)
    SELECT a.object_key,? FROM wallpaper_assets a JOIN wallpapers w ON w.id=a.wallpaper_id
    WHERE w.slug=? AND a.object_key NOT LIKE 'originals/%' AND a.role IN ('image','preview','thumbnail')
    ON CONFLICT(object_key) DO UPDATE SET retired_at_ms=excluded.retired_at_ms`, now, slug];
}

/** 仅验证本次提交的对象。原尺寸复用母版时只需核对一次。 */
async function verifyFiles(db: CatalogStore, workSlug: string, master: string, item: Pick<Manifest, "original" | "assets">) {
  const files = [
    { key: master, privateFile: true, file: item.original },
    ...item.assets.map(file => ({ key: assetKey(workSlug, file, item.original), privateFile: false, file })),
  ];
  for (const { key, privateFile, file } of files) {
    if (!privateFile && key === master) continue; // 同一份原件已在首项核验。
    const info = await db.head(privateFile, key);
    if (!info || info.size !== file.size_bytes || info.mime !== file.mime_type || info.sha256 !== file.sha256) {
      throw new ApiError(409, "对象不存在或元数据不符，拒绝发布");
    }
  }
}

/** 完整发布允许更新同规格，追加设备仅插入，沿用其他设备的编号和存储键。 */
function registerAssets(statements: Statement[], workSlug: string, dbId: number | null,
  item: { original?: Manifest["original"]; assets: Manifest["assets"] }, now: number, upsert: boolean) {
  for (const a of item.assets) {
    statements.push([`INSERT INTO wallpaper_assets(wallpaper_id,target,role,variant,object_key,mime_type,
      width,height,size_bytes,sha256,duration_ms,video_codec,frame_rate,created_at_ms)
      VALUES((SELECT id FROM wallpapers WHERE slug=? AND id=COALESCE(?,id)),?,?,?,?,?,?,?,?,?,?,?,?,?)` + (upsert ? `
      ON CONFLICT(wallpaper_id,target,role,variant) DO UPDATE SET
        object_key=excluded.object_key,mime_type=excluded.mime_type,width=excluded.width,height=excluded.height,
        size_bytes=excluded.size_bytes,sha256=excluded.sha256,duration_ms=excluded.duration_ms,
        video_codec=excluded.video_codec,frame_rate=excluded.frame_rate` : ""),
      workSlug, dbId, a.target, a.role, a.variant, assetKey(workSlug, a, item.original),
      a.mime_type, a.width, a.height, a.size_bytes, a.sha256, a.duration_ms ?? null,
      a.video_codec ?? null, a.frame_rate ?? null, now]);
  }
  statements.push([`DELETE FROM retired_assets WHERE object_key IN
    (SELECT object_key FROM wallpaper_assets WHERE wallpaper_id=(SELECT id FROM wallpapers WHERE slug=?))`, workSlug]);
}

/** 将两种数据库的唯一键和版本冲突统一转为可重试的业务错误。 */
async function commitAssets(db: CatalogStore, statements: Statement[]) {
  try {
    await db.batch(statements);
  } catch (error) {
    const reason = error instanceof Error ? error.message + " " + String(error.cause) : "";
    if (/unique constraint|not null constraint|not-null constraint/i.test(reason))
      throw new ApiError(409, "图片重复或作品已变化，请刷新后重试");
    throw error;
  }
}

/** 只登记缺少的设备。事务内再次检查版本和设备，冲突时整个批次回滚。 */
export async function addTarget(db: CatalogStore, data: z.infer<typeof targetImages> &
  { id: string; db_id: number; updated_at_ms: number }) {
  const [work] = await db.query<{ status: string; original_sha256: string | null }>([
    "SELECT status,original_sha256 FROM wallpapers WHERE id=? AND slug=? AND updated_at_ms=?",
    data.db_id, data.id, data.updated_at_ms]);
  if (!work) throw new ApiError(409, "作品已变化，请刷新");
  const current = await db.query<{ target: string; sha256: string }>([
    "SELECT target,sha256 FROM wallpaper_assets WHERE wallpaper_id=?", data.db_id]);
  if (current.some(a => a.target === data.target)) throw new ApiError(409, "该设备已有版本，无法重复添加");
  if (current.length + data.assets.length > 40) throw new ApiError(400, "作品资源不能超过 40 项");
  if (work.original_sha256 === data.original.sha256 || current.some(a => a.sha256 === data.original.sha256))
    throw new ApiError(409, "请选择该设备专用的图片", "duplicate_image");
  await checkOriginal(db, data.id, data.original.sha256);
  await verifyFiles(db, data.id, originalKey(data.id, data.original), data);

  const now = Math.max(Date.now(), data.updated_at_ms + 1);
  const statements: Statement[] = [[`UPDATE wallpapers SET updated_at_ms=CASE
    WHEN updated_at_ms=? AND NOT EXISTS (SELECT 1 FROM wallpaper_assets WHERE wallpaper_id=? AND target=?)
    THEN CAST(? AS BIGINT) ELSE NULL END WHERE slug=? AND id=?`,
    data.updated_at_ms, data.db_id, data.target, now, data.id, data.db_id]];
  registerAssets(statements, data.id, data.db_id, data, now, false);
  await commitAssets(db, statements);
  return { id: data.id, target: data.target, status: work.status, asset_count: data.assets.length };
}

/** 给旧桌面视频追加一份短片，核对原片摘要和上传对象。版本检查与插入在同一事务内完成。 */
export async function addVideoPreview(db: CatalogStore, data: {
  id: string; db_id: number; updated_at_ms: number; video_sha256: string; preview: Manifest["assets"][number];
}) {
  const { id, db_id, updated_at_ms, video_sha256, preview } = data;
  const [work] = await db.query(["SELECT id FROM wallpapers WHERE id=? AND slug=? AND updated_at_ms=?",
    db_id, id, updated_at_ms]);
  if (!work) throw new ApiError(409, "作品已变化，请刷新");
  const assets = await db.query<{ target: string; role: string; sha256: string }>(
    ["SELECT target,role,sha256 FROM wallpaper_assets WHERE wallpaper_id=?", db_id]);
  if (assets.length >= 40) throw new ApiError(400, "作品资源不能超过 40 项");
  const desktop = assets.filter(a => a.target === "desktop");
  if (!desktop.some(a => a.role === "video" && a.sha256 === video_sha256))
    throw new ApiError(409, "原片与当前桌面视频不一致");
  if (desktop.some(a => a.role === "video_preview")) throw new ApiError(409, "已有预览片，请刷新");
  if (assets.some(a => a.role === "video" && a.sha256 === preview.sha256))
    throw new ApiError(400, "不能用原片作为预览片");
  const info = await db.head(false, assetKey(id, preview));
  if (!info || info.size !== preview.size_bytes || info.mime !== preview.mime_type || info.sha256 !== preview.sha256)
    throw new ApiError(409, "预览片不存在或文件信息不符");
  const now = Math.max(Date.now(), updated_at_ms + 1);
  const statements: Statement[] = [[`UPDATE wallpapers SET updated_at_ms=CASE
    WHEN updated_at_ms=? AND NOT EXISTS (SELECT 1 FROM wallpaper_assets WHERE wallpaper_id=?
      AND target='desktop' AND role='video_preview')
    THEN CAST(? AS BIGINT) ELSE NULL END WHERE slug=? AND id=?`, updated_at_ms, db_id, now, id, db_id]];
  registerAssets(statements, id, db_id, { assets: [preview] }, now, false);
  await commitAssets(db, statements);
  return { id, asset_count: 1 };
}

/** 同一 slug 的清单代表全部设备，重新发布时保留作品创建时间和首次发布时间。 */
export async function publish(db: CatalogStore, item: Manifest, submission?: Submission) {
  const workSlug = item.slug;
  const replacing = submission?.replace;
  const image = item.original.mime_type.startsWith("image/") && !item.assets.some(a => a.role === "video");
  const hash = image ? item.original.sha256 : null;
  if (hash) await checkOriginal(db, workSlug, hash);
  const [existing] = await db.query<{id:number; original_key:string; original_sha256:string | null; updated_at_ms:number}>([
    "SELECT id,original_key,original_sha256,updated_at_ms FROM wallpapers WHERE slug=?", workSlug]);
  if (replacing) {
    if (!existing || Number(existing.id) !== replacing.db_id || Number(existing.updated_at_ms) !== replacing.updated_at_ms)
      throw new ApiError(409, "作品已变化，请刷新后再替换");
    const targets = new Set(item.assets.map(a => a.target));
    const [other] = await db.query(["SELECT id FROM wallpaper_assets WHERE wallpaper_id=? AND " +
      "(target<>? OR role NOT IN ('thumbnail','preview','image')) LIMIT 1", replacing.db_id, item.assets[0].target]);
    if (!image || targets.size !== 1 || other || item.assets.some(a => !["image","thumbnail","preview"].includes(a.role)))
      throw new ApiError(409, "仅支持替换同一设备的纯图片作品");
  } else if (existing && existing.original_sha256 && existing.original_sha256 !== hash) {
    throw new ApiError(409, "母版不同，请在后台确认替换");
  }
  const master = hash && existing?.original_sha256 === hash && existing.original_key
    ? existing.original_key : originalKey(workSlug, item.original);
  await verifyFiles(db, workSlug, master, item);

  const now = Math.max(Date.now(), Number(existing?.updated_at_ms ?? 0) + 1);
  const status = submission?.status ?? "published";
  const statements: Statement[] = [];
  if (!submission) statements.push(
    ["INSERT INTO categories(slug,name) VALUES(?,?) ON CONFLICT(slug) DO NOTHING",
      item.category.slug, item.category.name]);
  const fields = [item.description ?? null, item.dominant_color ?? null,
    item.source_type, item.attribution ?? null, item.source_url ?? null, status, now, status === "published" ? now : null,
    master, hash];
  if (existing && (!submission || replacing)) {
    // 若 HEAD 期间发生编辑，触发非空约束回滚整个批次，避免后续语句写入过期清单。
    statements.push([`UPDATE wallpapers SET category_id=(SELECT id FROM categories WHERE slug=?),
      title=CASE WHEN updated_at_ms=? THEN ? ELSE NULL END,
      description=?,dominant_color=?,source_type=?,attribution=?,source_url=?,status=?,updated_at_ms=?,
      published_at_ms=COALESCE(published_at_ms,?),original_key=?,original_sha256=?
      WHERE slug=? AND id=?`, item.category.slug, Number(existing.updated_at_ms), item.title, ...fields, workSlug, Number(existing.id)]);
    statements.push(retireAssets(workSlug, now));
  } else {
    statements.push([`INSERT INTO wallpapers(slug,created_at_ms,category_id,title,description,dominant_color,source_type,
      attribution,source_url,status,updated_at_ms,published_at_ms,original_key,original_sha256)
      VALUES(?,?,(SELECT id FROM categories WHERE slug=?),?,?,?,?,?,?,?,?,?,?,?)`, workSlug, now, item.category.slug, item.title, ...fields]);
  }
  // D1 同一批次内用 slug 取刚刚写入的数字主键，避免依赖连接级自增值。
  // 同一设备、用途与规格复用资源编号，完整清单中移除的规格才删除。
  if (existing) {
    const variants = item.assets.map(a => [a.target, a.role, a.variant].join("/"));
    statements.push([`DELETE FROM wallpaper_assets WHERE wallpaper_id=(SELECT id FROM wallpapers WHERE slug=?)
      AND (target || '/' || role || '/' || variant) NOT IN (${variants.map(() => "?").join(",")})`,
      workSlug, ...variants]);
  }
  registerAssets(statements, workSlug, existing ? Number(existing.id) : null, item, now, true);
  if (submission) statements.push(...submission.relations);
  await commitAssets(db, statements);
  return { id: workSlug, status, asset_count: item.assets.length };
}

/** 列表和详情只接受可公开的设备与作品标识。 */
const listParams = z.strictObject({
  target,
  category: slug.optional(),
  q: z.string().trim().min(1).max(80).optional(),
  sort: z.enum(["latest", "oldest"]).default("latest"),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.string().regex(/^\d{1,16}:[a-z0-9-]{1,80}$/).optional(),
});

/** 两种驱动对 bigint 的读取类型不同，统一返回毫秒数和布尔标记。 */
export type Entry = {
  id: string; slug: string; title: string; category: string; category_name: string;
  dominant_color: string | null; source_type: string; published_at_ms: string | number;
  thumbnail_key: string; target: string; has_image: number; has_video: number;
};

/** 作品列表、专题和详情使用同一投影，避免遗漏分类和设备字段。 */
export const entryFields = `e.slug AS id, e.slug, e.title, c.slug AS category, c.name AS category_name,
  e.dominant_color, e.source_type, e.published_at_ms, e.target, e.thumbnail_key, e.has_image, e.has_video`;

/** 仅通过公开域名输出已登记的公开对象，不接受自定义地址、私有前缀和路径跳转。 */
export function publicUrl(base: string, key: string) {
  if (!isPublicKey(key)) throw new Error("无效的分发对象键");
  return `${base}/${key}`;
}

/** 只给查询命中的成品签名，预览文件统一使用可缓存的公开地址。 */
export async function assetUrl(base: string, key: string, role: string) {
  if (process.env.R2_BUCKET && (role === "image" || role === "video")) return r2Client().download(key);
  return publicUrl(base, key);
}

/** 剥离内部存储字段，保持列表与详情的公共字段一致。 */
export function summary(row: Entry, base: string) {
  return {
    id: row.id, slug: row.slug, title: row.title, category: row.category, category_name: row.category_name,
    dominant_color: row.dominant_color, source_type: row.source_type, target: row.target,
    published_at_ms: Number(row.published_at_ms), has_image: !!row.has_image,
    has_video: !!row.has_video, thumbnail_url: publicUrl(base, row.thumbnail_key),
  };
}

/** 用发布时间和公开 slug 双游标翻页，发布时间相同也不会漏掉作品。 */
export async function list(db: CatalogStore, params: URLSearchParams, base: string) {
  const { target, category, q, sort, limit, cursor } = listParams.parse(Object.fromEntries(params));
  const query: Statement = [`SELECT ${entryFields} FROM catalog_entries e
    JOIN categories c ON c.id=e.category_id WHERE e.target=?`, target];
  if (category) {
    query[0] += " AND c.slug=?";
    query.push(category);
  }
  if (q) {
    // 关键词按字面匹配。标签用 EXISTS，命中多个标签也只占一行。
    const term = "%" + q.replace(/[!%_]/g, "!$&") + "%";
    query[0] += ` AND (LOWER(e.title) LIKE LOWER(?) ESCAPE '!' OR LOWER(e.slug) LIKE LOWER(?) ESCAPE '!'
      OR LOWER(c.name) LIKE LOWER(?) ESCAPE '!' OR EXISTS (
        SELECT 1 FROM wallpaper_tags wt JOIN tags t ON t.id=wt.tag_id
        WHERE wt.wallpaper_id=e.wallpaper_id AND LOWER(t.name) LIKE LOWER(?) ESCAPE '!'))`;
    query.push(term, term, term, term);
  }
  const direction = sort === "latest" ? "DESC" : "ASC";
  if (cursor) {
    const [ms, id] = cursor.split(":");
    const time = z.int().nonnegative().parse(Number(ms));
    const op = sort === "latest" ? "<" : ">";
    query[0] += ` AND (e.published_at_ms ${op} ? OR (e.published_at_ms = ? AND e.slug ${op} ?))`;
    query.push(time, time, id);
  }
  query[0] += ` ORDER BY e.published_at_ms ${direction}, e.slug ${direction} LIMIT ?`;
  query.push(limit + 1);
  const rows = await db.query<Entry>(query);
  const items = rows.slice(0, limit).map(row => summary(row, base));
  const last = items.at(-1);
  return { items, next_cursor: last && rows.length > limit ? `${last.published_at_ms}:${last.id}` : null };
}

/** 详情与资源同一次查询，避免下架或重新发布时返回不同版本的内容。 */
export async function detail(db: CatalogStore, id: string, params: URLSearchParams, base: string, includeDownloads = true) {
  const device = target.parse(params.get("target"));
  const rows = await db.query<Entry & {
    description: string | null; attribution: string | null; source_url: string | null;
    role: string; variant: string; object_key: string; mime_type: string; width: number; height: number;
    size_bytes: string | number; sha256: string; duration_ms: string | number | null;
    video_codec: string | null; frame_rate: number | null;
  }>([`SELECT ${entryFields}, w.description, w.attribution, w.source_url, a.role, a.variant, a.object_key,
    a.mime_type, a.width, a.height, a.size_bytes, a.sha256, a.duration_ms, a.video_codec, a.frame_rate
    FROM catalog_entries e JOIN categories c ON c.id=e.category_id JOIN wallpapers w ON w.id=e.wallpaper_id
    JOIN wallpaper_assets a ON a.wallpaper_id=e.wallpaper_id AND a.target=e.target
    WHERE e.slug=? AND e.target=? ORDER BY a.role, a.variant`, slug.parse(id), device]);
  if (!rows.length) throw new ApiError(404, "未找到适用于该设备的壁纸");
  const assets = await Promise.all(rows.map(async a => ({
    role: a.role, variant: a.variant, // 网页首屏只用预览和规格，点击下载时另行核验并签名。
    url: !includeDownloads && (a.role === "image" || a.role === "video") ? "" : await assetUrl(base, a.object_key, a.role), mime_type: a.mime_type,
    width: a.width, height: a.height, size_bytes: Number(a.size_bytes), sha256: a.sha256,
    duration_ms: a.duration_ms === null ? null : Number(a.duration_ms), video_codec: a.video_codec,
    frame_rate: a.frame_rate,
  })));
  const a = rows[0];
  return { ...summary(a, base),
    description: a.description, attribution: a.attribution, source_url: a.source_url, assets };
}

/** 网页点击下载时重新检查作品可见性和文件摘要，只为选中的成品签发附件链接。 */
export async function browserDownload(db: CatalogStore, id: string, params: URLSearchParams, base: string) {
  const input = z.strictObject({ target, sha256: z.string().regex(/^[0-9a-f]{64}$/) }).parse(Object.fromEntries(params));
  const [row] = await db.query<{ object_key: string; mime_type: string; width: number; height: number }>([
    `SELECT a.object_key,a.mime_type,a.width,a.height FROM catalog_entries e
     JOIN wallpaper_assets a ON a.wallpaper_id=e.wallpaper_id AND a.target=e.target
     WHERE e.slug=? AND e.target=? AND a.sha256=? AND a.role IN ('image','video') LIMIT 1`,
    slug.parse(id), input.target, input.sha256,
  ]);
  if (!row) throw new ApiError(404, "壁纸已更新或下架，请重新选择");
  const filename = `${id}-${row.width}x${row.height}.${extension(row.mime_type)}`;
  const url = process.env.R2_BUCKET ? await r2Client().download(row.object_key, filename) : publicUrl(base, row.object_key);
  return { url, filename };
}
