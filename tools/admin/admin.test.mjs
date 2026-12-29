import assert from "node:assert/strict";
import { test } from "node:test";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { groupCommand, wallpaperCommand } from "./commands.mjs";
import { adminClient } from "./client.mjs";

const work = { id: "sky", db_id: 8, updated_at_ms: 25, status: "draft", title: "天空", category: "nature",
  tags: ["blue"], collections: [], assets: [], source_type: "ai" };
const library = { items: [work], categories: [{ id: "nature", name: "自然", is_visible: 1 }],
  tags: [{ id: "wind" }], collections: [], scopes: ["wallpaper:read", "wallpaper:write", "wallpaper:delete", "group:write"] };

test("默认预演只读取当前资料，编辑保留未指定字段，整理仅追加关联", async () => {
  const client = { find: async () => library };
  const edit = await wallpaperCommand(client, "edit", "sky", { title: "晴空" });
  assert.equal(edit.title, "晴空");
  assert.deepEqual(edit.tags, work.tags);
  assert.deepEqual(edit.version, { db_id: 8, updated_at_ms: 25 });
  const organize = await wallpaperCommand(client, "organize", "sky", { tags: "wind,wind" });
  assert.deepEqual(organize.tags, ["wind"]);
  await assert.rejects(wallpaperCommand(client, "publish", "sky", { apply: true }), /wallpaper:publish/);
  await assert.rejects(wallpaperCommand(client, "organize", "sky", { tags: "missing" }), /分组不存在/);
});

test("删除与分组覆盖必须确认同一目标，确认后按当前版本执行并回查", async () => {
  const sent = [];
  const client = { find: async () => library, command: async data => sent.push(data),
    list: async () => sent.length ? { items: [] } : library };
  await assert.rejects(groupCommand(client, "categories", "edit", "nature", { apply: true, name: "测试" }), /--confirm/);
  await assert.rejects(wallpaperCommand(client, "delete", "sky", { apply: true, confirm: "sea" }), /--confirm/);
  assert.equal(sent.length, 0);
  const result = await wallpaperCommand(client, "delete", "sky", { apply: true, confirm: "sky" });
  assert.equal(result.deleted, true);
  assert.deepEqual(sent, [{ action: "delete", id: "sky", db_id: 8, updated_at_ms: 25 }]);
});

test("禁止将本地凭据发往远程，生产强制 HTTPS，禁止重定向和传递多余凭据", async t => {
  const previous = { ...process.env };
  t.after(() => { process.env = previous; });
  process.env.AGENT_ADMIN_TOKEN = "l".repeat(40);
  process.env.YUNYU_ADMIN_PROD_TOKEN = "p".repeat(40);
  process.env.YUNYU_ADMIN_LOCAL_URL = "https://example.test";
  process.env.YUNYU_ADMIN_PROD_URL = "http://example.test";
  assert.throws(() => adminClient(), /回环/);
  assert.throws(() => adminClient("prod"), /HTTPS/);
  assert.throws(() => adminClient("production"), /--env/);
  process.env.YUNYU_ADMIN_PROD_URL = "https://example.test";
  t.mock.method(globalThis, "fetch", async (url, init) => {
    assert.equal(url, "https://example.test/api/v1/agent/library?q=%238");
    assert.equal(init.redirect, "error");
    assert.deepEqual(init.headers, { Authorization: "Bearer " + process.env.YUNYU_ADMIN_PROD_TOKEN });
    return Response.json(library);
  });
  assert.equal((await adminClient("prod").list({ q: "#8" })).items[0].db_id, 8);
});

test("命令行拒绝重复开关和互相冲突的执行方式", () => {
  for (const flags of [["--dry-run", "--apply"], ["--env", "local", "--env", "prod"], ["--aply"]]) {
    const result = spawnSync(process.execPath, [fileURLToPath(new URL("index.mjs", import.meta.url)),
      "wallpaper", "delete", "sky", ...flags], { encoding: "utf8", env: {} });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /重复|不能同时使用|Unknown option/);
  }
});
