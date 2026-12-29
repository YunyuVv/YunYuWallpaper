import { timingSafeEqual } from "node:crypto";
import { ZodError } from "zod";
import { ApiError } from "./catalog.ts";

/** 只允许 HTTPS 分发域名。本地 D1 模式可使用仅开发期启用的公开桶读取路由。 */
export function mediaBase(request: Request) {
  const base = process.env.MEDIA_BASE_URL;
  if (!base && process.env.NODE_ENV === "development" && !process.env.DATABASE_URL) {
    return new URL("/api/v1/local-assets", request.url).href;
  }
  if (base) {
    const url = new URL(base);
    if (url.protocol === "https:" && !url.username && !url.password && !url.search && !url.hash) {
      return url.href.replace(/\/+$/, "");
    }
  }
  throw new ApiError(503, "未配置分发域名");
}

/** 写入口默认关闭，令牌只由可信发布工具和后台持有。 */
export function authorize(request: Request) {
  const secret = process.env.PUBLISH_TOKEN;
  if (!secret || secret.length < 32) throw new ApiError(503, "发布入口未启用");
  const expected = Buffer.from("Bearer " + secret);
  const actual = Buffer.from(request.headers.get("authorization") ?? "");
  if (expected.length !== actual.length || !timingSafeEqual(expected, actual)) {
    throw new ApiError(401, "发布凭据无效");
  }
}

/** 禁止缓存管理响应和未发布状态，未知故障不把 SQL、地址或凭据返回给客户端。 */
export async function respond(action: () => Promise<unknown>) {
  const headers = { "Cache-Control": "no-store" };
  try {
    return Response.json(await action(), { headers });
  } catch (error) {
    if (error instanceof ApiError) return Response.json({ error: error.message, code: error.code }, { headers, status: error.status });
    if (error instanceof ZodError) {
      return Response.json({ error: "参数无效", field: error.issues[0].path.join(".") }, { headers, status: 400 });
    }
    console.error("图库请求失败", error instanceof Error ? error.name : "未知错误");
    return Response.json({ error: "图库服务暂不可用" }, { headers, status: 503 });
  }
}
