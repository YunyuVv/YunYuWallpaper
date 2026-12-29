import { createHash } from "node:crypto";
import { lstat, mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, extname, join, resolve } from "node:path";
import { generate } from "../image/index.mjs";
import { links, validate } from "./commands.mjs";
import { need } from "./client.mjs";

const maximum = 32 * 1024 * 1024;
const image = /\.(png|jpe?g|webp|avif|heic)$/i;

/** 只读取所选目录第一层的普通图片，防止跟随链接或递归上传未选定素材。 */
export async function inputs(path) {
  const entry = await lstat(path);
  if (entry.isFile() && image.test(path)) return [resolve(path)];
  if (!entry.isDirectory()) throw new Error("请选择静态图片或目录");
  const files = (await readdir(path, { withFileTypes: true }))
    .filter(file => file.isFile() && !file.name.startsWith(".") && image.test(file.name))
    .map(file => resolve(path, file.name)).sort();
  if (!files.length) throw new Error("目录内没有可上传的图片");
  return files;
}

/** 先查完整母版摘要，再按服务端桶模式生成规格。成功与失败均清理本次临时产物。 */
export async function uploadImage(client, path, replaceId, options, seen) {
  const info = await lstat(path);
  if (!info.isFile() || !image.test(path) || !info.size || info.size > maximum) throw new Error("请选择 32 MiB 以内的静态图片");
  const hash = createHash("sha256").update(await readFile(path)).digest("hex");
  const id = replaceId ?? options.slug ?? "img-" + hash.slice(0, 20);
  if (seen.has(hash)) return { skipped: "批内重复", id: seen.get(hash) };
  const { matches } = await client.command({ action: "checkImages", hashes: [hash] });
  if (matches.length && !replaceId) return { skipped: "图库已有同一母版", id: matches[0].id };
  if (matches.some(match => match.id !== id)) throw new Error("母版已被其他作品使用");
  const data = replaceId ? await client.find(id) : await client.list({ id });
  const old = data.items[0];
  if (old && !replaceId) throw new Error("标识已存在，请先核对作品");
  const target = old?.assets[0]?.target ?? options.target ?? "desktop";
  if (old?.assets.some(a => a.target !== target || a.role.startsWith("video"))) throw new Error("仅可替换同一设备的静态作品");
  const status = old?.status ?? options.status ?? "draft";
  need(data, "wallpaper:write");
  if (status === "published") need(data, "wallpaper:publish");
  const category = data.categories.find(c => c.id === (old?.category ?? options.category));
  if (!category || (!old && status === "published" && !category.is_visible)) throw new Error("请指定已有分类，直接上架需要可见分类");
  const refs = old ? { tags: old.tags, collections: old.collections } : links(data, options);
  const title = old?.title ?? options.title ?? basename(path, extname(path));
  const dir = await mkdtemp(join(tmpdir(), "yunyu-admin-"));
  try {
    const output = join(dir, "work");
    const { item, manifest } = await generate(path, output, id, title, category.id, category.name,
      old?.source_type ?? options.source ?? "ai", target, data.singleBucket);
    if (item.original.sha256 !== hash) throw new Error("处理期间原图已变化");
    if (old) {
      item.description = old.description ?? undefined;
      item.attribution = old.attribution ?? undefined;
      item.source_url = old.source_url ?? undefined;
    }
    const command = validate({ ...refs, item, status, ...(old
      ? { action: "replace", db_id: old.db_id, updated_at_ms: old.updated_at_ms }
      : { action: "create" }) }, options, Boolean(old));
    const files = JSON.parse(await readFile(manifest, "utf8"));
    const uploads = [{ path, meta: item.original }, ...item.assets.map((meta, i) =>
      ({ path: resolve(output, files.assets[i].path), meta })).filter(file => file.path !== path)];
    if (uploads.some(file => file.meta.size_bytes > maximum)) throw new Error("单个成品超过 32 MiB");
    if (options.apply) {
      for (const file of uploads) await client.upload(id, file.meta, await readFile(file.path));
      await client.command(command);
      const saved = (await client.find(id)).items[0];
      if (saved.status !== status || !item.assets.every(a => saved.assets.some(b =>
        b.role === a.role && b.variant === a.variant && b.target === a.target && b.sha256 === a.sha256)))
        throw new Error("作品已提交，回查不一致，请核对后台");
    }
    seen.set(hash, id);
    return { id, title, category: category.id, ...refs, status, target, sha256: hash, color: item.dominant_color,
      assets: item.assets.map(a => a.role + "/" + a.variant), files: uploads.length };
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
