import { timingSafeEqual } from "node:crypto";
import { changeLibrary, library, mutation } from "./admin.ts";
import { ApiError } from "./catalog.ts";
import type { CatalogStore } from "./database";

const permissions = ["wallpaper:read", "wallpaper:write", "wallpaper:publish", "group:write", "wallpaper:delete"] as const;
/** 令牌权限由服务端固定，客户端不能在请求中自行提升。 */
type Scope = typeof permissions[number];

/** 未授予的操作一律拒绝，区分身份错误和权限不足。 */
export function requireScope(scopes: ReadonlySet<string>, scope: Scope) {
  if (!scopes.has(scope)) throw new ApiError(403, "缺少权限 " + scope);
}

/** 独立 Bearer 入口，不读取网页 Cookie，也不接受旧的全量发布令牌。 */
export function authorizeAgent(request: Request) {
  const token = process.env.AGENT_ADMIN_TOKEN;
  if (!token || !/^[!-~]{32,256}$/.test(token) || token === process.env.PUBLISH_TOKEN || token === process.env.ADMIN_PASSWORD)
    throw new ApiError(503, "Agent 管理入口未启用或令牌配置无效");
  const expected = Buffer.from("Bearer " + token);
  const value = Buffer.from(request.headers.get("authorization") ?? "");
  if (value.length !== expected.length || !timingSafeEqual(value, expected)) throw new ApiError(401, "Agent 凭据无效");
  const scopes = new Set((process.env.AGENT_ADMIN_SCOPES?.trim() || "wallpaper:read").split(/[,\s]+/));
  if ([...scopes].some(s => !permissions.some(p => p === s))) throw new ApiError(503, "Agent 权限配置无效");
  requireScope(scopes, "wallpaper:read");
  return scopes;
}

/** 管理命令只需要资料和规格，跳过逐张签名，不输出存储地址、数据库信息和下载凭据。 */
export async function agentLibrary(db: CatalogStore, params: URLSearchParams, scopes: ReadonlySet<string>) {
  const { items, categories, tags, collections, stats, matched, pages, singleBucket } = await library(db, params, null);
  return { items: items.map(work => ({ ...work, assets: work.assets.map(({ url: _, ...asset }) => asset) })),
    categories, tags, collections, stats, matched, pages, singleBucket, scopes: [...scopes] };
}

/** 所有 Agent 写操作沿用后台校验。编辑和替换只能保持原状态，上下架单独授权。 */
export async function agentCommand(db: CatalogStore, raw: unknown, scopes: ReadonlySet<string>) {
  const data = mutation.parse(raw);
  requireScope(scopes, "wallpaper:read");
  switch (data.action) {
    case "checkImages": break;
    case "changeStatus":
      requireScope(scopes, "wallpaper:publish");
      if (!data.version) throw new ApiError(400, "上下架需要版本");
      break;
    case "delete":
      requireScope(scopes, "wallpaper:delete");
      break;
    case "removeGroup":
    case "saveGroup":
      requireScope(scopes, "group:write");
      if (data.action === "removeGroup") requireScope(scopes, "wallpaper:delete");
      break;
    case "create":
      requireScope(scopes, "wallpaper:write");
      if (data.status === "published") requireScope(scopes, "wallpaper:publish");
      break;
    case "addTarget":
    case "organize":
    case "replace":
    case "edit": {
      requireScope(scopes, "wallpaper:write");
      const version = data.action === "edit" ? data.version : data;
      if (!version) throw new ApiError(400, "编辑需要版本");
      const id = data.action === "replace" ? data.item.slug : data.id;
      const [work] = await db.query<{status: string}>([
        "SELECT status FROM wallpapers WHERE slug=? AND id=? AND updated_at_ms=?", id, version.db_id, version.updated_at_ms]);
      if (!work) throw new ApiError(409, "作品已变化，请刷新");
      if ("status" in data && data.status !== work.status) throw new ApiError(400, "请单独执行上下架");
      if (work.status === "published") requireScope(scopes, "wallpaper:publish");
      break;
    }
    default: {
      const unknown: never = data;
      throw new ApiError(403, "不支持该操作");
    }
  }
  return changeLibrary(db, data);
}
