/** 返回当前服务的存活状态，供容器与 Workers 预览环境检查。 */
export function GET(): Response {
  return Response.json({ status: "ok" }, {
    headers: { "Cache-Control": "no-store" },
  });
}
