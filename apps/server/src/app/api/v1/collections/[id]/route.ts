import { collectionDetail } from "@/lib/discovery";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 根据专题 slug 读取信息及分页作品。 */
export function GET(request: Request, context: RouteContext<"/api/v1/collections/[id]">) {
  return respond(async () => collectionDetail(store(), (await context.params).id, new URL(request.url).searchParams, mediaBase(request)));
}
