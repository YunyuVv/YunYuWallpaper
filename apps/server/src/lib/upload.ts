import { createHash } from "node:crypto";
import { z } from "zod";
import { asset, assetKey, file, originalKey, slug } from "./manifest.ts";
import { ApiError, checkOriginal } from "./catalog.ts";
import type { CatalogStore } from "./database";

/** 上传只能选择作品和规格，禁止由浏览器传入对象键或桶名。 */
const descriptor = z.strictObject({ id: slug, meta: z.union([file, asset]) });

/** 单次只接收一份有明确大小的文件，服务端重新计算摘要，重试不能覆盖旧对象。 */
export async function upload(request: Request, db: CatalogStore,
  put: (privateFile: boolean, key: string, bytes: ArrayBuffer, mime: string, hash: string) => Promise<void>) {
  const raw = request.headers.get("x-yunyu-file");
  let input: unknown;
  try { input = JSON.parse(raw ?? "null"); }
  catch { throw new ApiError(400, "文件信息格式错误"); }
  const { id, meta } = descriptor.parse(input);
  if (meta.size_bytes > 32 * 1024 * 1024) throw new ApiError(413, "单个文件不能超过 32 MiB");
  if (Number(request.headers.get("content-length")) !== meta.size_bytes ||
      request.headers.get("content-type") !== meta.mime_type) throw new ApiError(400, "文件规格不一致");
  if (!("role" in meta) && meta.mime_type.startsWith("image/")) await checkOriginal(db, id, meta.sha256);
  // 若 API 调用方把同一份原件再次作为成品发送，只复用已经核验过的对象。
  if (process.env.R2_BUCKET && "role" in meta && (meta.role === "image" || meta.role === "video")) {
    const master = await db.head(true, originalKey(id, meta));
    if (master?.sha256 === meta.sha256 && master.size === meta.size_bytes && master.mime === meta.mime_type) {
      return { reused: true };
    }
  }
  const key = "role" in meta ? assetKey(id, meta) : originalKey(id, meta);
  const privateFile = !("role" in meta);
  const exists = await db.head(privateFile, key);
  if (exists) {
    if (exists.sha256 !== meta.sha256 || exists.size !== meta.size_bytes || exists.mime !== meta.mime_type) {
      throw new ApiError(409, "已有文件与上传内容不一致");
    }
    return { reused: true };
  }
  const bytes = await request.arrayBuffer();
  if (bytes.byteLength !== meta.size_bytes || createHash("sha256").update(new Uint8Array(bytes)).digest("hex") !== meta.sha256) {
    throw new ApiError(400, "文件校验失败");
  }
  await put(privateFile, key, bytes, meta.mime_type, meta.sha256);
  return { reused: false };
}
