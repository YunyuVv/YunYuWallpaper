import { directory } from "@/lib/discovery";
import { store } from "@/lib/database";
import { mediaBase, respond } from "@/lib/http";

/** 列出公开且适用当前设备的专题。 */
export function GET(request: Request) {
  return respond(() => directory(store(), "collections", new URL(request.url).searchParams, mediaBase(request)));
}
