import { detail } from "@/lib/catalog";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 返回单个作品适用于指定设备的所有公开规格及下载地址。 */
export function GET(request: Request, context: RouteContext<"/api/v1/wallpapers/[id]">) {
  return respond(async () => detail(store(), (await context.params).id,
    new URL(request.url).searchParams, mediaBase(request)));
}
