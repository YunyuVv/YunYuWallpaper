import { isPublicKey } from "@/lib/manifest";
import { bindings } from "@/lib/database";
import type { Headers as WorkerHeaders } from "@cloudflare/workers-types";

/** 开发期模拟公开桶直链，只读取公开作品前缀，支持本地视频拖动。 */
export async function GET(request: Request, context: RouteContext<"/api/v1/local-assets/[...key]">) {
  if (process.env.NODE_ENV !== "development" || process.env.DATABASE_URL) {
    return new Response(null, { status: 404 });
  }
  const key = (await context.params).key.join("/");
  if (!isPublicKey(key)) return new Response(null, { status: 404 });
  const bytes = request.headers.get("range");
  // Wrangler 代理接受 Web Headers，Worker 侧的类型还带有专属 getAll 方法。
  const rangeHeaders = bytes ? new Headers({ range: bytes }) as unknown as WorkerHeaders : undefined;
  const object = await bindings().PUBLIC_MEDIA.get(key, { range: rangeHeaders });
  if (!object) return new Response(null, { status: 404 });
  const headers = new Headers({ "Content-Type": object.httpMetadata?.contentType ?? "application/octet-stream",
    "Accept-Ranges": "bytes", "Cache-Control": "no-store" });
  const range = object.range;
  if (bytes && range && "offset" in range && range.offset !== undefined && range.length !== undefined) {
    headers.set("Content-Range", `bytes ${range.offset}-${range.offset + range.length - 1}/${object.size}`);
  }
  return new Response(object.body as unknown as ReadableStream, {
    status: headers.has("Content-Range") ? 206 : 200, headers,
  });
}
