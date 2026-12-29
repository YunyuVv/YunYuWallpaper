import { browserDownload } from "@/lib/catalog";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 返回当前规格的下载地址，文件数据直接由对象存储传输。 */
export function GET(request: Request, context: RouteContext<"/api/v1/wallpapers/[id]/download">) {
  return respond(async () => browserDownload(store(), (await context.params).id,
    new URL(request.url).searchParams, mediaBase(request)));
}
