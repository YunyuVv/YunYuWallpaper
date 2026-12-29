import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { authenticate, checkOrigin } from "@/lib/session";
import { storeUpload } from "@/lib/store-upload";

/** 两种运行环境使用同一规则，条件写入防止并发覆盖母版。 */
export function PUT(request: Request) {
  return respond(async () => {
    checkOrigin(request);
    const db = store();
    await authenticate(request, db);
    return storeUpload(request, db);
  });
}
