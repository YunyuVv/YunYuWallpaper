import assert from "node:assert/strict";
import { test } from "node:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { uploadImage } from "./upload.mjs";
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

test("添加版本必须明确指定一种设备，禁止混入改状态或标题的开关", () => {
  for (const flags of [[], ["--target", "ipad"], ["--target", "phone", "--status", "published"],
    ["--target", "tablet", "--title", "替换"]]) {
    const result = spawnSync(process.execPath, [fileURLToPath(new URL("index.mjs", import.meta.url)),
      "wallpaper", "add-target", "sky", "test.png", ...flags], { encoding: "utf8", env: {} });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /--target|无效或重复/);
  }
});

test("添加设备版本预演不上传，提交只传增量，回查必须保留原设备", async t => {
  const dir = mkdtempSync(join(tmpdir(), "yunyu-target-test-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, "phone.png");
  const result = spawnSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=180x390", "-frames:v", "1", path]);
  if (result.error?.code === "ENOENT") return t.skip("需要 FFmpeg 生成测试图片");
  assert.equal(result.status, 0);
  const old = { ...work, assets: [{ target: "desktop", role: "image", variant: "4k", sha256: "a".repeat(64) }] };
  const uploaded = [];
  let payload;
  let dropOld = false;
  const client = {
    /** 模拟查重和提交，记录实际写命令。 */
    async command(data) {
      if (data.action === "checkImages") return { matches: [] };
      payload = data;
    },
    /** 以设备规格验证单桶原件只传一次。 */
    async upload(id, meta) { uploaded.push(meta); },
    /** 模拟提交成功以及旧设备意外丢失两种回查结果。 */
    async find() {
      const assets = payload ? [...(dropOld ? [] : old.assets), ...payload.assets] : old.assets;
      return { ...library, singleBucket: true, items: [{ ...old, assets }] };
    },
  };
  /** 每次操作按独立命令行调用构造查重上下文。 */
  const add = (target, apply) => uploadImage(client, path, "sky", { target, apply }, new Map(), "add-target");
  await assert.rejects(add("desktop", true), /已有版本/);
  assert.equal((await add("phone", false)).target, "phone");
  assert.equal(uploaded.length, 0);
  assert.equal(payload, undefined);
  await add("phone", true);
  assert.equal(payload.action, "addTarget");
  assert.equal(payload.updated_at_ms, old.updated_at_ms);
  assert.equal(payload.status, undefined);
  assert.equal(uploaded.length, 3);
  assert.ok(payload.assets.every(a => a.target === "phone"));
  assert.equal(payload.assets.at(-1).sha256, payload.original.sha256);
  payload = undefined;
  dropOld = true;
  await assert.rejects(add("tablet", true), /回查不一致/);
});
