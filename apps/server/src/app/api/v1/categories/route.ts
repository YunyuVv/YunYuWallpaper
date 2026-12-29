import { directory } from "@/lib/discovery";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 列出当前设备有可下载作品的分类。 */
export function GET(request: Request) {
  return respond(() => directory(store(), "categories", new URL(request.url).searchParams, mediaBase(request)));
}
