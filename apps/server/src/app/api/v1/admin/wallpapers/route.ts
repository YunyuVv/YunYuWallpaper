import { ApiError, publish } from "@/lib/catalog";
import { store } from "@/lib/database";
import { authorize, mediaBase, respond } from "@/lib/http";
import { manifest } from "@/lib/manifest";

/** 只接收可信工具提交的元数据，文件字节由工具直接上传 R2。 */
export function POST(request: Request) {
  return respond(async () => {
    authorize(request);
    mediaBase(request);
    if (!request.headers.get("content-type")?.startsWith("application/json")) {
      throw new ApiError(415, "需要 JSON 清单");
    }
    const input = await request.json().catch(() => { throw new ApiError(400, "JSON 格式错误"); });
    const item = manifest.parse(input);
    return publish(store(), item);
  });
}
