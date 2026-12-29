import { agentCommand, agentLibrary, authorizeAgent } from "@/lib/agent";
import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { ApiError } from "@/lib/catalog";

/** 列表支持精确 slug 和分页，鉴权成功后才连接图库。 */
export function GET(request: Request) {
  return respond(async () => {
    const scopes = authorizeAgent(request);
    return agentLibrary(store(), new URL(request.url).searchParams, scopes);
  });
}

/** 不接受网页会话或表单，只执行已授权的管理命令。 */
export function POST(request: Request) {
  return respond(async () => {
    const scopes = authorizeAgent(request);
    if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json")
      throw new ApiError(415, "请提交 JSON");
    return agentCommand(store(), await request.json().catch(() => null), scopes);
  });
}
