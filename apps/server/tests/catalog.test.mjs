import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { manifest, assetKey, originalKey } from "../src/lib/manifest.ts";
import { list, detail, publish } from "../src/lib/catalog.ts";
import { authorize } from "../src/lib/http.ts";

const base = "https://cdn.example.test";
const file = { mime_type: "image/png", size_bytes: 12, sha256: "a".repeat(64) };
const photo = { ...file, target: "desktop", role: "image", variant: "4k", width: 3840, height: 2160 };
const video = { ...photo, mime_type: "video/mp4", role: "video", duration_ms: 1234, frame_rate: 24, video_codec: "h264" };
const item = {
  slug: "hills", title: "青丘", source_type: "ai", category: { slug: "nature", name: "自然" }, original: file,
  assets: [{ ...photo, role: "thumbnail", variant: "small" }, photo, video],
};

/** 运行原版建表 SQL，使用独立内存库和元数据映射验证发布事务。 */
function fixture(t) {
  const sql = new DatabaseSync(":memory:");
  t.after(() => sql.close());
  sql.exec(readFileSync(new URL("../db/migrations/0001_catalog.sql", import.meta.url), "utf8"));
  const objects = new Map();
  return {
    sql,
    /** 按真实对象键准备两类桶的返回数据。 */
    upload(work) {
      objects.set("private/" + originalKey(work.slug), work.original);
      for (const a of work.assets) objects.set("public/" + assetKey(work.slug, a), a);
    },
    /** 未上传或访问错误的桶时返回空结果。 */
    async head(privateFile, key) {
      const meta = objects.get((privateFile ? "private/" : "public/") + key);
      return meta && { size: meta.size_bytes, mime: meta.mime_type, sha256: meta.sha256 };
    },
    /** 使用驱动参数绑定执行生产查询。 */
    async query([statement, ...params]) {
      return sql.prepare(statement).all(...params);
    },
    /** 模拟 D1 batch 的原子提交语义。 */
    async batch(statements) {
      sql.exec("BEGIN");
      try {
        for (const [statement, ...params] of statements) sql.prepare(statement).run(...params);
        sql.exec("COMMIT");
      } catch (error) {
        sql.exec("ROLLBACK");
        throw error;
      }
    },
  };
}

test("拒绝无令牌、错误摘要、缺少封面、跨端拼接及错误视频参数", t => {
  const previous = process.env.PUBLISH_TOKEN;
  t.after(() => {
    if (previous === undefined) delete process.env.PUBLISH_TOKEN;
    else process.env.PUBLISH_TOKEN = previous;
  });
  delete process.env.PUBLISH_TOKEN;
  const request = new Request("https://example.test");
  assert.throws(() => authorize(request), { status: 503 });
  process.env.PUBLISH_TOKEN = "t".repeat(32);
  assert.throws(() => authorize(request), { status: 401 });
  assert.ok(manifest.safeParse(item).success);
  for (const patch of [
    { slug: "../x" }, { dominant_color: "#12345G" }, { original: { ...file, sha256: "z".repeat(64) } },
    { assets: [photo, video] }, { assets: [item.assets[0], { ...photo, target: "phone" }] },
    { assets: [...item.assets, photo] }, { assets: [item.assets[0], { ...video, frame_rate: 0 }] },
  ]) assert.equal(manifest.safeParse({ ...item, ...patch }).success, false);
});

test("发布、重复发布、设备隔离、隐藏分类和私有母版隔离", async t => {
  const db = fixture(t);
  const params = new URLSearchParams("target=desktop");
  await assert.rejects(publish(db, item), { status: 409 });
  db.upload(item);
  await publish(db, item);
  await publish(db, item);
  const page = await list(db, params, base);
  assert.equal(page.items.length, 1);
  assert.equal(page.items[0].has_video, true);
  const work = await detail(db, item.slug, params, base);
  assert.equal(work.assets.length, 3);
  assert.ok(work.assets.every(a => a.url.startsWith(base + "/wallpapers/")));
  assert.doesNotMatch(JSON.stringify(work), /originals|object_key|thumbnail_key/);
  await assert.rejects(detail(db, item.slug, new URLSearchParams("target=phone"), base), { status: 404 });
  db.sql.exec("UPDATE categories SET is_visible=0");
  assert.equal((await list(db, params, base)).items.length, 0);
  await assert.rejects(detail(db, item.slug, params, base), { status: 404 });
});

test("资源登记失败时旧版可见内容保持完整", async t => {
  const db = fixture(t);
  db.upload(item);
  await publish(db, item);
  db.sql.exec("CREATE TRIGGER fail BEFORE INSERT ON wallpaper_assets BEGIN SELECT RAISE(ABORT, 'test'); END");
  await assert.rejects(publish(db, { ...item, title: "新标题" }), /test/);
  const work = await detail(db, item.slug, new URLSearchParams("target=desktop"), base);
  assert.equal(work.title, item.title);
  assert.equal(work.assets.length, 3);
});

test("同一毫秒发布按 ID 分页，无重复或遗漏", async t => {
  const db = fixture(t);
  for (const slug of ["a", "b", "c"]) {
    const work = { ...item, slug };
    db.upload(work);
    await publish(db, work);
  }
  db.sql.exec("UPDATE wallpapers SET published_at_ms=1234");
  const params = new URLSearchParams("target=desktop&category=nature&limit=2");
  const first = await list(db, params, base);
  assert.deepEqual(first.items.map(i => i.id), ["c", "b"]);
  params.set("cursor", first.next_cursor);
  const second = await list(db, params, base);
  assert.deepEqual(second.items.map(i => i.id), ["a"]);
  assert.equal(second.next_cursor, null);
});
