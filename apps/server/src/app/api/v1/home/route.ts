import { home } from "@/lib/discovery";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 一次读取精选作品、最新列表、分类和专题入口。 */
export function GET(request: Request) {
  return respond(() => home(store(), new URL(request.url).searchParams, mediaBase(request)));
}
