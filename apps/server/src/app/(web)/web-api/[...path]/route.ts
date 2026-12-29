import { origin } from "../../source.ts";

/** 只转发访客页的公开 GET 查询。目标域名由部署配置决定，管理会话、上游响应头和重定向均不透传。 */
export async function GET(request: Request, context: RouteContext<"/web-api/[...path]">) {
  const path = (await context.params).path.join("/");
  const { search, searchParams } = new URL(request.url);
  const headers = { "Cache-Control": "no-store" };
  if (!origin || !/^(?:home|categories|collections(?:\/[a-z0-9-]{1,80})?|wallpapers(?:\/[a-z0-9-]{1,80}(?:\/download)?)?)$/.test(path)) {
    return new Response(null, { status: 404, headers });
  }
  if (searchParams.get("target") !== "desktop" || searchParams.getAll("target").length !== 1) {
    return new Response(null, { status: 400, headers });
  }
  try {
    const response = await fetch(origin + "/api/v1/" + path + search, {
      cache: "no-store", redirect: "error", credentials: "omit",
      signal: AbortSignal.any([request.signal, AbortSignal.timeout(15000)]),
    });
    if (!response.ok) return new Response(null, { status: response.status, headers });
    if (response.headers.get("content-type")?.split(";")[0] !== "application/json") {
      return new Response(null, { status: 502, headers });
    }
    return Response.json(await response.json(), { headers });
  } catch {
    return new Response(null, { status: 502, headers });
  }
}
