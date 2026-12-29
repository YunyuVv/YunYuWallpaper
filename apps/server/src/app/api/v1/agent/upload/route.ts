import { authorizeAgent, requireScope } from "@/lib/agent";
import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { storeUpload } from "@/lib/store-upload";

/** 独立鉴权，服务端校验实际字节，不向工具下发对象存储凭据。 */
export function PUT(request: Request) {
  return respond(async () => {
    requireScope(authorizeAgent(request), "wallpaper:write");
    return storeUpload(request, store());
  });
}
