import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";
import { authenticate, checkOrigin } from "@/lib/session";
import { library, changeLibrary } from "@/lib/admin";

/** 已登录管理员可以分页读取草稿、下架及已发布内容。 */
export function GET(request: Request) {
  return respond(async () => {
    const db = store();
    await authenticate(request, db);
    const base = mediaBase(request);
    return library(db, new URL(request.url).searchParams, base.startsWith("http:") ? "/api/v1/local-assets" : base);
  });
}

/** 后台写操作始终与命令行发布令牌隔离。 */
export function POST(request: Request) {
  return respond(async () => {
    checkOrigin(request);
    const db = store();
    await authenticate(request, db);
    return changeLibrary(db, await request.json().catch(() => null));
  });
}
