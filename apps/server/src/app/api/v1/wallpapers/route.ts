import { list } from "@/lib/catalog";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 查询当前设备可下载的已发布作品。 */
export function GET(request: Request) {
  return respond(() => list(store(), new URL(request.url).searchParams, mediaBase(request)));
}
