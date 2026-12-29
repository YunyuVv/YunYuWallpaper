import assert from "node:assert/strict";
import { test } from "node:test";

// 独立测试进程使用示例域名，所有网络请求由测试替身接管。
process.env.NEXT_PUBLIC_WEB_CATALOG_URL = "https://gallery.example.com/";
const { catalogOrigin } = await import("../src/app/(web)/source.ts");
const { GET } = await import("../src/app/(web)/web-api/[...path]/route.ts");

/** 生成本机访客查询，附带的管理会话不得被转发到远端。 */
function query(path, search = "target=desktop") {
  const request = new Request("http://localhost:16666/web-api/" + path + "?" + search,
    { headers: { Cookie: "test=private", Authorization: "Bearer test" } });
  return GET(request, { params: Promise.resolve({ path: path.split("/") }) });
}

test("Web 图库留空时同源，外部根域名规范化并拒绝路径和凭据", () => {
  assert.equal(catalogOrigin(), "");
  assert.equal(catalogOrigin("  "), "");
  assert.equal(catalogOrigin(" https://GALLERY.example.com:443/ "), "https://gallery.example.com");
  for (const url of ["http://example.com", "https://example.com/api/v1", "https://example.com?q=1",
    "https://example.com#abc", "https://user:test@example.com", "https://example.com:abc"]) {
    assert.throws(() => catalogOrigin(url), /NEXT_PUBLIC_WEB_CATALOG_URL/);
  }
});

test("Web 图库只转发指定域名的公开桌面查询，不转发凭据和上游 Cookie", async t => {
  const fetcher = t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, "https://gallery.example.com/api/v1/wallpapers?target=desktop&q=summer");
    assert.equal(options.credentials, "omit");
    assert.equal(options.headers, undefined);
    assert.equal(options.redirect, "error");
    return Response.json({ items: [] }, { headers: { "Set-Cookie": "other=value" } });
  });
  for (const path of ["admin", "admin/wallpapers", "local-assets/file", "wallpapers/../admin"]) {
    assert.equal((await query(path)).status, 404);
  }
  assert.equal((await query("home", "target=phone")).status, 400);
  assert.equal((await query("home", "target=desktop&target=phone")).status, 400);
  const response = await query("wallpapers", "target=desktop&q=summer");
  assert.equal(fetcher.mock.callCount(), 1);
  assert.equal(response.headers.get("set-cookie"), null);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), { items: [] });
});

test("远端下架、非 JSON 和连接中断均不回退本机图库", async t => {
  const fetcher = t.mock.method(globalThis, "fetch", async () => new Response(null, { status: 404 }));
  assert.equal((await query("wallpapers/archived")).status, 404);
  fetcher.mock.mockImplementation(async () => new Response("<html>"));
  assert.equal((await query("home")).status, 502);
  fetcher.mock.mockImplementation(async () => { throw new Error("offline"); });
  assert.equal((await query("categories")).status, 502);
});

test("独立作品路径和旧书签只接受公开标识，搜索保留分类和特殊字符", async () => {
  const { legacyPath, searchPath, wallpaperPath, validSlug } = await import("../src/app/(web)/routes.ts");
  assert.equal(wallpaperPath("summer-breeze"), "/wallpapers/summer-breeze");
  assert.equal(legacyPath("#wallpaper/summer-breeze"), "/wallpapers/summer-breeze");
  assert.equal(legacyPath("#saved"), "/favorites");
  assert.equal(legacyPath("#library"), "/wallpapers");
  assert.equal(legacyPath("#discover"), "/");
  for (const name of ["..", "admin/data", "a?b", "%2F", "x".repeat(81), "a--b"]) {
    assert.equal(validSlug(name), false);
    assert.equal(legacyPath("#wallpaper/" + name), null);
  }
  const search = new URL(searchPath("/categories/nature", " 远山 & 夕阳 "), "https://example.com");
  assert.equal(search.pathname, "/categories/nature");
  assert.equal(search.searchParams.get("q"), "远山 & 夕阳");
});

test("外部专题可按游标翻页，管理路径和嵌套路径不透传", async t => {
  const fetcher = t.mock.method(globalThis, "fetch", async () => Response.json({ items: [] }));
  assert.equal((await query("collections")).status, 200);
  assert.equal((await query("collections/summer", "target=desktop&cursor=1:2:summer")).status, 200);
  assert.equal(fetcher.mock.calls[1].arguments[0],
    "https://gallery.example.com/api/v1/collections/summer?target=desktop&cursor=1:2:summer");
  assert.equal((await query("collections/summer/admin")).status, 404);
  assert.equal(fetcher.mock.callCount(), 2);
});
