import { ApiError } from "./catalog";
import { mediaBucket, type CatalogStore } from "./database";
import { mediaBase } from "./http";
import { r2Client } from "./r2";
import { upload } from "./upload";

/** 网页与 Agent 独立鉴权后共用同一条条件写入路径，调用方不能指定桶和对象键。 */
export function storeUpload(request: Request, db: CatalogStore) {
  mediaBase(request);
  return upload(request, db, async (privateFile, key, body, mime, sha256) => {
    if (process.env.DATABASE_URL) {
      const result = await r2Client().request(privateFile, key, {
        method: "PUT", body, headers: { "Content-Type": mime, "If-None-Match": "*",
          "x-amz-content-sha256": sha256, "x-amz-meta-sha256": sha256 },
      });
      if (result.ok) return;
      if (result.status !== 412) throw new Error("R2 写入失败");
    } else {
      const bucket = mediaBucket(privateFile);
      if (await bucket.put(key, body, { sha256, onlyIf: { etagDoesNotMatch: "*" },
        httpMetadata: { contentType: mime }, customMetadata: { sha256 } })) return;
    }
    throw new ApiError(409, "文件刚被其他请求写入，请重试");
  });
}
