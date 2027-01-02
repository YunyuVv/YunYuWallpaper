import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { publicConfig } from "@/lib/system-config";

/** 返回指定平台已合并且允许公开的配置。 */
export function GET(request: Request) {
  return respond(() => publicConfig(store(), new URL(request.url).searchParams));
}
