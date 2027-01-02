import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { authenticate, checkOrigin } from "@/lib/session";
import { listConfigs, saveConfig } from "@/lib/system-config";

/** 仅向管理员提供完整的默认值、覆盖值和表单定义。 */
export function GET(request: Request) {
  return respond(async () => {
    const db = store();
    await authenticate(request, db);
    return { items: await listConfigs(db) };
  });
}

/** 只允许同源管理员按版本修改已注册的配置值。 */
export function POST(request: Request) {
  return respond(async () => {
    checkOrigin(request);
    const db = store();
    await authenticate(request, db);
    return saveConfig(db, await request.json().catch(() => null));
  });
}
