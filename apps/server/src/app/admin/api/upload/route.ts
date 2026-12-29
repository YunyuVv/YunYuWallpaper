import { ApiError } from "@/lib/catalog";
import { bindings, store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";
import { r2Client } from "@/lib/r2";
import { authenticate, checkOrigin } from "@/lib/session";
import { upload } from "@/lib/upload";

/** 两种运行环境使用同一规则，条件写入防止并发覆盖母版。 */
export function PUT(request: Request) {
  return respond(async () => {
    checkOrigin(request);
    const db = store();
    await authenticate(request, db);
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
        const bucket = privateFile ? bindings().ORIGINALS : bindings().PUBLIC_MEDIA;
        if (await bucket.put(key, body, { sha256, onlyIf: { etagDoesNotMatch: "*" },
          httpMetadata: { contentType: mime }, customMetadata: { sha256 } })) return;
      }
      throw new ApiError(409, "文件刚被其他请求写入，请重试");
    });
  });
}
