import { updateSupport } from "@/lib/customer-support";
import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { authenticate, checkOrigin } from "@/lib/session";

/** 仅允许同源、已登录的云屿管理员修改客服入口。 */
export function POST(request: Request) {
  return respond(async () => {
    checkOrigin(request);
    const db = store();
    await authenticate(request, db);
    return updateSupport(db, await request.json().catch(() => null));
  });
}
