import { readFile } from "node:fs/promises";
import { resolve } from "node:path";

export const dynamic = "force-static";

/** 构建时直接读取共享契约，部署产物无需连接仓库或外部文档服务。 */
export async function GET() {
  const spec = await readFile(resolve(process.cwd(), "../../packages/api-contracts/openapi.yaml"), "utf8");
  return new Response(spec, { headers: { "Content-Type": "text/plain; charset=utf-8" } });
}
