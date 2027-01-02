import { supportVisibility } from "@/lib/customer-support";
import { store } from "@/lib/database";
import { respond } from "@/lib/http";

/** 返回当前环境的客服显示状态，不缓存已关闭的开关。 */
export function GET() {
  return respond(() => supportVisibility(store()));
}
