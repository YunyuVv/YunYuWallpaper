import { agentCommand, agentLibrary, authorizeAgent, requireScope } from "../src/lib/agent.ts";
import { collectionDetail, directory, home } from "../src/lib/discovery.ts";
import { createHash } from "node:crypto";
import { authenticate, checkOrigin, login, sessionCookie } from "../src/lib/session.ts";
import { changeLibrary, library } from "../src/lib/admin.ts";
import { browseTables } from "../src/lib/table-browser.ts";
import { upload } from "../src/lib/upload.ts";
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { manifest, assetKey, originalKey } from "../src/lib/manifest.ts";
import { list, detail, publish, browserDownload } from "../src/lib/catalog.ts";
import { authorize } from "../src/lib/http.ts";

const numericMigration = readFileSync(new URL("../db/migrations/0003_numeric_ids.sql", import.meta.url), "utf8");
const sourcesMigration = readFileSync(new URL("../db/migrations/0004_image_sources.sql", import.meta.url), "utf8");
const base = "https://cdn.example.test";
const file = { mime_type: "image/png", size_bytes: 12, sha256: "a".repeat(64) };
const photo = { ...file, target: "desktop", role: "image", variant: "4k", width: 3840, height: 2160 };
const video = { ...photo, mime_type: "video/mp4", role: "video", duration_ms: 1234, frame_rate: 24, video_codec: "h264" };
const item = {
  slug: "hills", title: "青丘", source_type: "ai", category: { slug: "nature", name: "自然" }, original: file,
  assets: [{ ...photo, role: "thumbnail", variant: "small" }, photo, video],
};

/** 运行原版建表 SQL，使用独立内存库和元数据映射验证发布事务。 */
function fixture(t, legacy = false) {
  const sql = new DatabaseSync(":memory:");
  t.after(() => sql.close());
  sql.exec(readFileSync(new URL("../db/migrations/0001_catalog.sql", import.meta.url), "utf8"));
  sql.exec(readFileSync(new URL("../db/migrations/0002_admin.sql", import.meta.url), "utf8"));
  if (!legacy) sql.exec(numericMigration + sourcesMigration);
  const objects = new Map();
  return {
    sql,
    /** 按真实对象键准备两类桶的返回数据。 */
    upload(work) {
      objects.set("private/" + originalKey(work.slug, work.original), work.original);
      for (const a of work.assets) objects.set("public/" + assetKey(work.slug, a, work.original), a);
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
  const selection = new URLSearchParams({ target: "desktop", sha256: file.sha256 });
  const browser = await browserDownload(db, item.slug, selection, base);
  assert.ok(work.assets.some(a => a.role !== "thumbnail" && a.url === browser.url));
  assert.doesNotMatch(JSON.stringify(work), /originals|object_key|thumbnail_key/);
  await assert.rejects(detail(db, item.slug, new URLSearchParams("target=phone"), base), { status: 404 });
  db.sql.exec("UPDATE categories SET is_visible=0");
  assert.equal((await list(db, params, base)).items.length, 0);
  await assert.rejects(detail(db, item.slug, params, base), { status: 404 });
  await assert.rejects(browserDownload(db, item.slug, selection, base), { status: 404 });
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

test("草稿发布、封面、关联编辑、下架及多端规格保护", async t => {
  const db = fixture(t);
  const params = new URLSearchParams("target=desktop");
  const change = input => changeLibrary(db, input);
  const group = { action: "saveGroup", visible: true, order: 1 };
  await change({ ...group, kind: "categories", id: "nature", name: "自然" });
  await change({ ...group, kind: "tags", id: "grass", name: "草原" });
  await change({ ...group, kind: "collections", id: "spring", name: "春天" });
  const work = { ...item, assets: [...item.assets, { ...photo, role: "video_cover" },
    { ...photo, target: "phone" }, { ...item.assets[0], target: "phone" }] };
  const create = { action: "create", item: work, status: "draft", tags: ["grass"], collections: ["spring"] };
  db.upload(work);
  await change(create);
  await assert.rejects(change(create), { status: 409 });
  assert.equal((await list(db, params, base)).items.length, 0);
  const data = await library(db, new URLSearchParams("status=draft&q=青&category=nature"), base);
  assert.equal(data.matched, 1);
  assert.equal(data.stats.draft, 1);
  assert.equal(data.categories[0].used, 1);
  assert.deepEqual(data.items[0].tags, ["grass"]);
  assert.deepEqual(data.items[0].collections, ["spring"]);
  assert.ok(Number.isSafeInteger(data.items[0].updated_at_ms));
  assert.equal((await library(db, new URLSearchParams("type=video&target=phone"), base)).matched, 0);
  assert.equal((await library(db, new URLSearchParams("type=video&target=desktop"), base)).matched, 1);
  assert.equal((await library(db, new URLSearchParams("type=image&target=phone"), base)).matched, 1);
  await assert.rejects(library(db, new URLSearchParams("type=thumbnail"), base));
  const quick = { action: "changeStatus", id: item.slug, status: "archived" };
  await assert.rejects(change(quick), { status: 409 });
  await change({ ...quick, status: "published" });
  const published = await detail(db, item.slug, params, base);
  await change(quick);
  await assert.rejects(detail(db, item.slug, params, base), { status: 404 });
  await change({ ...quick, status: "published" });
  assert.deepEqual(await detail(db, item.slug, params, base), published);
  assert.deepEqual((await library(db, new URLSearchParams(), base)).items[0].tags, ["grass"]);
  assert.doesNotMatch(JSON.stringify(data), /originals|object_key/);
  await assert.rejects(change({ action: "removeGroup", kind: "tags", id: "grass" }), { status: 409 });
  const edit = { action: "edit", id: item.slug, title: "新标题", source_type: "ai", category: "nature",
    tags: [], collections: ["spring"], status: "published" };
  await change(edit);
  await change({ action: "removeGroup", kind: "tags", id: "grass" });
  const visible = await detail(db, item.slug, params, base);
  assert.equal(visible.title, "新标题");
  assert.ok(visible.assets.some(a => a.url.includes("/video_cover/")));
  assert.equal((await detail(db, item.slug, new URLSearchParams("target=phone"), base)).assets.length, 2);
  await assert.rejects(change({ ...edit, title: "应回滚", tags: ["missing"] }));
  assert.equal((await detail(db, item.slug, params, base)).title, "新标题");
  await change({ ...edit, status: "archived" });
  await assert.rejects(detail(db, item.slug, params, base), { status: 404 });
  await change({ ...group, kind: "categories", id: "nature", name: "自然", visible: false });
  await assert.rejects(change(edit), { status: 409 });
  await assert.rejects(change({ ...quick, status: "published" }), { status: 409 });
});

test("管理员会话校验来源、过期、轮换、撤销和尝试次数", async t => {
  const db = fixture(t);
  const previous = process.env.ADMIN_PASSWORD;
  t.after(() => {
    if (previous === undefined) delete process.env.ADMIN_PASSWORD;
    else process.env.ADMIN_PASSWORD = previous;
  });
  const url = "https://admin.example.test";
  const headers = { host: "admin.example.test", origin: url, "x-yunyu-admin": "1" };
  checkOrigin(new Request(url, { headers }));
  assert.throws(() => checkOrigin(new Request(url, { headers: { ...headers, origin: "https://evil.test" } })), { status: 403 });
  assert.throws(() => checkOrigin(new Request(url)), { status: 403 });
  delete process.env.ADMIN_PASSWORD;
  await assert.rejects(login(db, ""), { status: 503 });
  const secret = process.env.ADMIN_PASSWORD = "test-admin-password";
  const ticket = async () => new Request(url, { headers: { cookie: sessionCookie(await login(db, secret)).split(";")[0] } });
  const first = await ticket();
  await authenticate(first, db);
  const second = await ticket();
  await assert.rejects(authenticate(first, db), { status: 401 });
  process.env.ADMIN_PASSWORD = secret + "2";
  await assert.rejects(authenticate(second, db), { status: 401 });
  process.env.ADMIN_PASSWORD = secret;
  await authenticate(second, db, true);
  await assert.rejects(authenticate(second, db), { status: 401 });
  const last = await ticket();
  db.sql.exec("UPDATE admin_access SET expires_ms=0");
  await assert.rejects(authenticate(last, db), { status: 401 });
  for (let i = 0; i < 10; i++) await assert.rejects(login(db, "bad"), { status: 401 });
  await assert.rejects(login(db, secret), { status: 429 });
});

test("上传校验实际字节，分桶写入且拒绝覆盖母版", async t => {
  const db = fixture(t);
  const body = "example";
  const meta = { ...file, size_bytes: body.length, sha256: createHash("sha256").update(body).digest("hex") };
  const send = (data, id = item.slug) => upload(new Request(base, { method: "PUT", body,
    headers: { "content-type": data.mime_type, "content-length": String(data.size_bytes),
      "x-yunyu-file": JSON.stringify({ id, meta: data }) } }), db, async (privateFile, key) => {
    keys.push([privateFile, key]);
  });
  const keys = [];
  await assert.rejects(send(meta, "../x"));
  await assert.rejects(send({ ...meta, sha256: file.sha256 }), { status: 400 });
  await assert.rejects(send({ ...meta, size_bytes: 33554433 }), { status: 413 });
  await send(meta);
  const asset = { ...photo, ...meta };
  await send(asset);
  db.upload({ ...item, original: meta });
  assert.equal((await send(meta)).reused, true);
  await assert.rejects(send({ ...meta, sha256: meta.sha256.slice(0, 16) + "0".repeat(48) }), { status: 409 });
  assert.deepEqual(keys, [[true, originalKey(item.slug, meta)], [false, assetKey(item.slug, asset)]]);
});

test("只读浏览真实表、空表和分页，排除视图与内部表，隐藏会话摘要", async t => {
  const db = fixture(t);
  db.sql.exec("UPDATE admin_access SET session_hash='private-session'; CREATE TABLE sample(id INTEGER PRIMARY KEY AUTOINCREMENT, note TEXT)");
  const read = params => browseTables(db, new URLSearchParams(params));
  const first = await read("");
  assert.equal(first.table, "wallpapers");
  assert.deepEqual(first.rows, []);
  assert.ok(first.columns.includes("title"));
  assert.equal(first.tables.length, 10);
  assert.ok(!first.tables.includes("catalog_entries") && !first.tables.includes("sqlite_sequence"));
  const session = await read("table=admin_access");
  assert.equal(session.rows[0].session_hash, "已隐藏");
  assert.doesNotMatch(JSON.stringify(session), /private-session/);
  for (let id = 43; id > 0; id--) db.sql.prepare("INSERT INTO sample VALUES(?,?)").run(id, null);
  const second = await read("table=sample&page=2");
  assert.equal(second.total, 43);
  assert.equal(second.pages, 3);
  assert.equal(second.rows.length, 20);
  assert.equal(second.rows[0].id, 21);
  assert.equal(second.rows[0].note, null);
  assert.deepEqual((await read("table=sample&page=90")).rows.map(row => row.id), [41, 42, 43]);
  assert.equal((await read("table=sample&size=50")).rows.length, 43);
  await assert.rejects(read("table=sample%22%20WHERE%201=1"), { status: 404 });
  await assert.rejects(read("table=sqlite_sequence"), { status: 404 });
  await assert.rejects(read("page=0"));
  await assert.rejects(read("size=999"));
  await assert.rejects(read("sql=SELECT+1"));
});

test("0003 将旧主键映射为数字，保留公开标识、外键、排序、资源和管理员表", async t => {
  const db = fixture(t, true);
  db.sql.exec(`
    INSERT INTO categories(id,slug,name) VALUES('old-c','nature','自然');
    INSERT INTO tags(id,slug,name) VALUES('old-t','grass','草原');
    INSERT INTO collections(id,slug,name) VALUES('old-set','spring','春天');
    INSERT INTO wallpapers(id,slug,category_id,title,source_type,status,created_at_ms,updated_at_ms,published_at_ms)
      VALUES('old-w','hills','old-c','青丘','ai','published',10,20,15);
    INSERT INTO wallpaper_assets(id,wallpaper_id,target,role,variant,object_key,mime_type,width,height,size_bytes,sha256,created_at_ms)
      VALUES('old-a','old-w','desktop','image','4k','wallpapers/hills/image.png','image/png',3840,2160,12,'${file.sha256}',10),
            ('old-b','old-w','desktop','thumbnail','small','wallpapers/hills/thumb.png','image/png',640,360,9,'${file.sha256}',10);
    INSERT INTO wallpaper_tags VALUES('old-w','old-t');
    INSERT INTO collection_wallpapers VALUES('old-set','old-w',42);
    UPDATE admin_access SET attempts=3;
  `);
  db.sql.exec("BEGIN;" + numericMigration + sourcesMigration + "COMMIT;");
  assert.deepEqual(db.sql.prepare("PRAGMA foreign_key_check").all(), []);
  for (const table of ["categories", "wallpapers", "wallpaper_assets", "tags", "collections"]) {
    assert.equal(db.sql.prepare("SELECT typeof(id) AS kind FROM " + table).get().kind, "integer");
  }
  assert.equal(db.sql.prepare("SELECT attempts FROM admin_access").get().attempts, 3);
  const results = await library(db, new URLSearchParams({ q: "#1" }), base);
  assert.equal(results.items[0].db_id, 1);
  assert.equal(results.items[0].id, "hills");
  assert.deepEqual(results.items[0].tags, ["grass"]);
  assert.deepEqual(results.items[0].collections, ["spring"]);
  assert.equal(results.items[0].category, "nature");
  assert.equal(results.categories[0].used, 1);
  assert.equal((await library(db, new URLSearchParams({ q: "#2" }), base)).matched, 0);
  const params = new URLSearchParams("target=desktop");
  const work = await detail(db, "hills", params, base);
  assert.equal(work.published_at_ms, 15);
  assert.equal(work.id, "hills");
  assert.equal(work.assets[0].url, base + "/wallpapers/hills/image.png");
  await changeLibrary(db, { action: "edit", id: "hills", category: "nature", title: "青丘", source_type: "ai",
    status: "published", tags: ["grass"], collections: ["spring"] });
  assert.equal(db.sql.prepare("SELECT sort_order FROM collection_wallpapers").get().sort_order, 42);
  db.sql.exec("DELETE FROM wallpapers WHERE id=1");
  for (const table of ["wallpaper_assets", "wallpaper_tags", "collection_wallpapers"]) {
    assert.equal(db.sql.prepare("SELECT COUNT(*) AS n FROM " + table).get().n, 0);
  }
  db.upload(item);
  await publish(db, item);
  assert.ok(db.sql.prepare("SELECT id FROM wallpapers").get().id > 1);
});

test("重新发布复用同一规格的数字编号，允许更换缩略图规格和移除旧视频", async t => {
  const db = fixture(t);
  db.upload(item);
  await publish(db, item);
  const row = db.sql.prepare("SELECT id,wallpaper_id FROM wallpaper_assets WHERE role='image'");
  const original = row.get();
  const changed = { ...item, assets: [{ ...item.assets[0], variant: "tiny" }, { ...photo, sha256: "b".repeat(64) }] };
  db.upload(changed);
  await publish(db, changed);
  assert.deepEqual(row.get(), original);
  const detailPage = await detail(db, item.slug, new URLSearchParams("target=desktop"), base);
  assert.equal(detailPage.assets.length, 2);
  assert.equal(detailPage.has_video, false);
  assert.ok(detailPage.thumbnail_url.includes("tiny-"));
  assert.ok(detailPage.assets.some(a => a.sha256 === "b".repeat(64)));
});

test("静态图处理保留比例、限制长边、避免重复规格，短路径单独校验完整摘要", async () => {
  const { imageSpecs, imageSlug, dominantColor } = await import("../../../packages/media-processing/image.mjs");
  assert.equal(imageSpecs(5120, 2880, true).at(-1).variant, "5120x2880");
  assert.equal(imageSpecs(3840, 2160, true).filter(s => s.width === 3840).length, 1);
  assert.deepEqual(imageSpecs(3840, 2160).map(s => s.variant),
    ["640x360", "1600x900", "1920x1080", "2560x1440", "3840x2160"]);
  assert.deepEqual(imageSpecs(1200, 2400).map(s => s.variant), ["320x640", "800x1600", "960x1920", "1200x2400"]);
  assert.deepEqual(imageSpecs(300, 500).map(s => s.role), ["thumbnail", "preview", "image"]);
  assert.ok(imageSpecs(300, 500).every(s => s.width === 300 && s.height === 500));
  assert.match(imageSlug(), /^[a-f0-9]{20}$/);
  assert.equal(dominantColor(new Uint8Array([18, 52, 86]), 3), "#123456");
  assert.equal(originalKey("hills", file), "originals/hills/aaaaaaaaaaaaaaaa.png");
  assert.equal(assetKey("hills", { ...photo, variant: "3840x2160" }),
    "wallpapers/hills/desktop/image/3840x2160-aaaaaaaaaaaaaaaa.png");
});

test("静态图查重、版本冲突、替换、重复发布与下架删除保留旧母版", async t => {
  const db = fixture(t);
  const first = { ...item, assets: item.assets.slice(0, 2) };
  db.upload(first);
  await publish(db, first);
  const copy = { ...first, slug: "copied" };
  db.upload(copy);
  await assert.rejects(publish(db, copy), /图片已存在/);
  const work = () => db.sql.prepare("SELECT id AS db_id,updated_at_ms FROM wallpapers").get();
  const old = work();
  const remove = { action: "delete", id: first.slug, ...old };
  await assert.rejects(changeLibrary(db, remove), { status: 409 });
  const changed = { ...first, original: { ...file, sha256: "c".repeat(64) },
    assets: first.assets.map(a => ({ ...a, sha256: "b".repeat(64) })) };
  const replace = { action: "replace", ...old, status: "published", item: changed, tags: [], collections: [] };
  await assert.rejects(changeLibrary(db, replace), /对象不存在/);
  assert.deepEqual(work(), old);
  db.upload(changed);
  await assert.rejects(publish(db, changed), /母版不同/);
  await changeLibrary(db, replace);
  assert.equal(work().db_id, old.db_id);
  assert.ok(await db.head(true, originalKey(first.slug, first.original)));
  await assert.rejects(changeLibrary(db, replace), { status: 409 });
  await publish(db, changed);
  const count = table => db.sql.prepare("SELECT COUNT(*) AS n FROM " + table).get().n;
  assert.equal(count("retired_assets"), 2);
  await changeLibrary(db, { action: "changeStatus", id: first.slug, status: "archived" });
  await assert.rejects(changeLibrary(db, remove), { status: 409 });
  await changeLibrary(db, { ...remove, ...work() });
  assert.equal(count("wallpaper_assets"), 0);
  assert.equal(count("retired_assets"), 4);
  await publish(db, first);
  assert.equal(count("retired_assets"), 2);
});

test("替换不会清除其他设备或混合媒体，已过期的请求整批回滚", async t => {
  const db = fixture(t);
  const pics = { ...item, assets: item.assets.slice(0, 2) };
  const both = { ...pics, assets: [...pics.assets, ...pics.assets.map(a => ({ ...a, target: "phone" }))] };
  db.upload(both);
  await publish(db, both);
  const row = () => db.sql.prepare("SELECT id AS db_id,updated_at_ms FROM wallpapers").get();
  const edit = () => changeLibrary(db, { action: "replace", item: pics, ...row(), tags: [], collections: [], status: "draft" });
  await assert.rejects(edit(), { status: 409 });
  await publish(db, pics);
  const batch = db.batch.bind(db);
  db.batch = ops => {
    db.sql.exec("UPDATE wallpapers SET title='并发修改',updated_at_ms=updated_at_ms+1");
    return batch(ops);
  };
  await assert.rejects(edit(), { status: 409 });
  assert.equal(db.sql.prepare("SELECT title FROM wallpapers").get().title, "并发修改");
  assert.equal(db.sql.prepare("SELECT COUNT(*) AS n FROM wallpaper_assets").get().n, 2);
});

/** 固定同一发布时间并制造相同排序值，覆盖多标签匹配、多分类与专题分页。 */
async function discoveryFixture(t) {
  const db = fixture(t);
  for (const [slug, title, group] of [
    ["mist", "云雾 100%_!", "nature"], ["green-hills", "风过青丘", "nature"], ["paper", "夏日", "art"],
  ]) {
    const work = { ...item, slug, title, category: { slug: group, name: group === "art" ? "插画" : "自然" },
      original: { ...file, sha256: createHash("sha256").update(slug).digest("hex") }, assets: item.assets.slice(0, 2) };
    db.upload(work);
    await publish(db, work);
  }
  const group = { action: "saveGroup", kind: "collections", order: -1, visible: true, createOnly: true };
  await changeLibrary(db, { ...group, id: "featured", name: "首页精选", description: "精挑细选" });
  await changeLibrary(db, { ...group, id: "summer", name: "夏日" });
  await changeLibrary(db, { ...group, id: "empty", name: "暂无作品" });
  db.sql.exec(`
    UPDATE wallpapers SET published_at_ms=123;
    INSERT INTO tags(slug,name) VALUES('plant','绿植'),('green','绿色');
    INSERT INTO wallpaper_tags(wallpaper_id,tag_id) SELECT w.id,t.id FROM wallpapers w CROSS JOIN tags t WHERE w.slug='green-hills';
    INSERT INTO collection_wallpapers(collection_id,wallpaper_id,sort_order) SELECT c.id,w.id,CASE WHEN w.slug='mist' THEN -1 ELSE 0 END
      FROM collections c CROSS JOIN wallpapers w WHERE c.slug='featured' OR (c.slug='summer' AND w.slug='paper');
  `);
  return db;
}

test("公开搜索支持分类、标签、大小写和字面通配符，同名标签不重复计数", async t => {
  const db = await discoveryFixture(t);
  const search = async filters => (await list(db, new URLSearchParams({ target: "desktop", ...filters }), base)).items.map(i => i.id);
  for (const q of ["  风过  ", "HILL", "绿"]) assert.deepEqual(await search({ q }), ["green-hills"]);
  assert.deepEqual(await search({ q: "自然" }), ["mist", "green-hills"]);
  assert.deepEqual(await search({ q: "绿", category: "art" }), []);
  for (const q of ["%", "_", "!", "%_!"]) assert.deepEqual(await search({ q }), ["mist"]);
  assert.deepEqual(await search({ q: "' OR 1=1 --" }), []);
  for (const filters of [{ q: "  " }, { q: "a".repeat(81) }, { sort: "random" }]) await assert.rejects(search(filters));
  db.sql.exec("UPDATE wallpapers SET published_at_ms=20 WHERE slug='paper'");
  const params = new URLSearchParams("target=desktop&sort=oldest&limit=1");
  const ids = [];
  for (let i = 0; i < 3; i++) {
    const page = await list(db, params, base);
    ids.push(page.items[0].id);
    if (!page.next_cursor) break;
    params.set("cursor", page.next_cursor);
  }
  assert.deepEqual(ids, ["paper", "green-hills", "mist"]);
});

test("首页和目录按终端过滤，专题封面、计数和三列游标遵守人工顺序", async t => {
  const db = await discoveryFixture(t);
  const params = new URLSearchParams("target=desktop");
  const data = await home(db, params, base);
  assert.deepEqual(data.latest.items.map(w => w.id), ["paper", "mist", "green-hills"]);
  assert.deepEqual(data.featured.map(w => w.id), ["mist", "paper", "green-hills"]);
  assert.deepEqual(data.categories.items.map(c => [c.slug, c.count]), [["art", 1], ["nature", 2]]);
  assert.deepEqual(data.collections.items.map(c => c.slug), ["featured", "summer"]);
  assert.equal(data.collections.items[0].cover_url, data.featured[0].thumbnail_url);
  assert.doesNotMatch(JSON.stringify(data), /original_key|object_key|db_id|sha256|assets|originals\//);
  for (const kind of ["categories", "collections"]) {
    const filters = new URLSearchParams("target=desktop&limit=1");
    const first = await directory(db, kind, filters, base);
    filters.set("cursor", first.next_cursor);
    const second = await directory(db, kind, filters, base);
    assert.deepEqual([...first.items, ...second.items], data[kind].items);
    assert.equal(second.next_cursor, null);
  }
  params.set("limit", "1");
  for (const expected of data.featured) {
    const result = await collectionDetail(db, "featured", params, base);
    assert.equal(result.collection.description, "精挑细选");
    assert.equal(result.collection.count, 3);
    assert.deepEqual(result.items, [expected]);
    if (expected.id === "green-hills") assert.equal(result.next_cursor, null);
    else params.set("cursor", result.next_cursor);
  }
  const phone = new URLSearchParams("target=phone");
  assert.deepEqual((await home(db, phone, base)).featured, []);
  await assert.rejects(collectionDetail(db, "featured", phone, base), { status: 404 });
  await assert.rejects(collectionDetail(db, "empty", params, base), { status: 404 });
});

test("隐藏专题、分类或下架时立即更新所有入口，冲突新建不会覆盖精选", async t => {
  const db = await discoveryFixture(t);
  const params = new URLSearchParams("target=desktop");
  await assert.rejects(changeLibrary(db, { action: "saveGroup", kind: "collections", id: "featured", name: "覆盖",
    visible: true, order: 1, createOnly: true }), { status: 409 });
  db.sql.exec(`UPDATE categories SET is_visible=0 WHERE slug='art';
    UPDATE wallpapers SET status='archived' WHERE slug='mist'`);
  const data = await home(db, params, base);
  assert.deepEqual(data.featured.map(w => w.id), ["green-hills"]);
  assert.deepEqual(data.latest.items, data.featured);
  assert.equal(data.categories.items.length, 1);
  assert.equal(data.collections.items.length, 1);
  assert.equal(data.collections.items[0].count, 1);
  assert.equal(data.collections.items[0].name, "首页精选");
  db.sql.exec("UPDATE collections SET is_visible=0");
  assert.deepEqual((await home(db, params, base)).featured, []);
  assert.deepEqual((await directory(db, "collections", params, base)).items, []);
  await assert.rejects(collectionDetail(db, "featured", params, base), { status: 404 });
  await assert.rejects(directory(db, "categories", new URLSearchParams("target=desktop&cursor=oops"), base));
  await assert.rejects(collectionDetail(db, "summer", new URLSearchParams("target=desktop&cursor=2:slug"), base));
  await assert.rejects(home(db, new URLSearchParams("target=unknown"), base));
});

test("批量预检按母版查重，整理仅追加关联，版本冲突与隐藏分类不能影响成功项", async t => {
  const db = fixture(t);
  const change = input => changeLibrary(db, input);
  const work = { ...item, assets: item.assets.slice(0, 2) };
  db.upload(work);
  await publish(db, work);
  const second = { ...work, slug: "other", original: { ...file, sha256: "b".repeat(64) } };
  db.upload(second);
  await publish(db, second);
  const found = await change({ action: "checkImages", hashes: [file.sha256, file.sha256, "c".repeat(64)] });
  assert.deepEqual(found.matches.map(row => row.id), ["hills"]);
  await assert.rejects(change({ action: "checkImages", hashes: ["wrong"] }));
  await assert.rejects(change({ action: "checkImages", hashes: Array(81).fill(file.sha256) }));
  for (const [kind, id] of [["categories","blue"], ["categories","hidden"], ["tags","sky"], ["tags","sea"],
    ["collections","today"], ["collections","summer"]]) {
    await change({ action: "saveGroup", kind, id, name: id, order: 0, visible: id !== "hidden" });
  }
  /** 每次操作都从当前页快照读取版本，模拟多窗口编辑。 */
  const current = async id => (await library(db, new URLSearchParams(), base)).items.find(w => w.id === id);
  /** 批量管理只发送作品标识、版本和本次增量。 */
  const patch = w => ({ action: "organize", id: w.id, db_id: w.db_id, updated_at_ms: w.updated_at_ms, tags: [], collections: [] });
  const original = await current("hills");
  const old = patch(original);
  await change({ ...old, tags: ["sky"], collections: ["today"] });
  await assert.rejects(change({ ...old, category: "blue" }), { status: 409 });
  const updated = patch(await current("hills"));
  await change({ ...updated, category: "blue", tags: ["sky","sea"], collections: ["summer"] });
  const latest = await current("hills");
  assert.deepEqual(latest.tags.sort(), ["sea","sky"]);
  assert.deepEqual(latest.collections.sort(), ["summer","today"]);
  assert.equal(latest.category, "blue");
  assert.deepEqual(latest.assets, original.assets);
  assert.equal(latest.status, "published");
  const other = patch(await current("other"));
  await assert.rejects(change({ ...other, category: "hidden" }), { status: 409 });
  await assert.rejects(change({ ...other, category: "blue", tags: ["sky"], collections: ["missing"] }), { status: 409 });
  assert.deepEqual(patch(await current("other")), other);
  assert.equal((await current("other")).category, "nature");
  assert.deepEqual((await current("other")).tags, []);
  assert.equal((await current("hills")).category, "blue");
  const archive = { action: "changeStatus", id: latest.id, status: "archived" };
  await assert.rejects(change({ ...archive, version: { db_id: old.db_id, updated_at_ms: old.updated_at_ms } }), { status: 409 });
  await change({ ...archive, version: { db_id: latest.db_id, updated_at_ms: latest.updated_at_ms } });
  assert.equal((await current("hills")).status, "archived");
});

test("单桶只公开缩略图和预览，签名仅指向已发布规格，原件复用且不参与清理", async t => {
  const env = { R2_BUCKET: "test-bucket", R2_ACCOUNT_ID: "0".repeat(32),
    R2_ACCESS_KEY_ID: "test-key", R2_SECRET_ACCESS_KEY: "test-secret" };
  const previous = { ...process.env };
  Object.assign(process.env, env);
  t.after(() => {
    for (const name of Object.keys(env)) {
      if (previous[name] === undefined) delete process.env[name];
      else process.env[name] = previous[name];
    }
  });
  const db = fixture(t);
  const small = { ...photo, variant: "1080p", width: 1920, height: 1080, sha256: "b".repeat(64) };
  const work = { ...item, assets: [{ ...item.assets[0], sha256: "c".repeat(64) },
    { ...small, role: "preview", sha256: "d".repeat(64) }, small, photo] };
  db.upload(work);
  const duplicate = new Request("https://example.test", { method: "PUT", headers: {
    "x-yunyu-file": JSON.stringify({ id: work.slug, meta: photo }),
    "content-type": file.mime_type, "content-length": String(file.size_bytes),
  } });
  assert.deepEqual(await upload(duplicate, db, () => assert.fail("原图不应重复写入")), { reused: true });
  const params = new URLSearchParams("target=desktop");
  await publish(db, work);
  const result = await detail(db, work.slug, params, base);
  assert.ok(result.thumbnail_url.startsWith(base + "/thumbnails/"));
  assert.ok(result.assets.find(a => a.role === "preview").url.startsWith(base + "/previews/"));
  for (const asset of result.assets.filter(a => a.role === "image")) {
    const url = new URL(asset.url);
    assert.equal(url.host, env.R2_ACCOUNT_ID + ".r2.cloudflarestorage.com");
    assert.equal(url.searchParams.get("X-Amz-Expires"), "600");
    assert.equal(url.searchParams.get("X-Amz-Signature").length, 64);
    assert.equal(url.pathname, "/test-bucket/" + (asset.variant === "4k"
      ? originalKey(work.slug, file) : assetKey(work.slug, small)));
  }
  const selected = new URLSearchParams({ target: "desktop", sha256: file.sha256 });
  const attachment = await browserDownload(db, work.slug, selected, base);
  const signed = new URL(attachment.url);
  assert.equal(attachment.filename, "hills-3840x2160.png");
  assert.equal(signed.pathname, "/test-bucket/" + originalKey(work.slug, file));
  assert.equal(signed.searchParams.get("response-content-disposition"), 'attachment; filename="hills-3840x2160.png"');
  assert.equal(signed.searchParams.get("X-Amz-Expires"), "600");
  assert.equal(signed.searchParams.get("X-Amz-Signature").length, 64);
  for (const [target, sha256] of [["phone", file.sha256], ["desktop", "c".repeat(64)], ["desktop", "d".repeat(64)]]) {
    await assert.rejects(browserDownload(db, work.slug, new URLSearchParams({ target, sha256 }), base), { status: 404 });
  }
  await assert.rejects(browserDownload(db, work.slug, new URLSearchParams("target=desktop&sha256=bad"), base), { name: "ZodError" });
  const { assetUrl, publicUrl } = await import("../src/lib/catalog.ts");
  assert.throws(() => publicUrl(base, "originals/hills/photo.png"));
  await assert.rejects(assetUrl(base, "originals/../other/file.jpg", "image"));
  await assert.rejects(assetUrl(base, "originals/hills/photo.png", "preview"));
  delete process.env.R2_SECRET_ACCESS_KEY;
  await assert.rejects(detail(db, work.slug, params, base), /R2/);
  // 服务端直出作品页不需要签名凭据，也不能将成品地址嵌入页面。
  const display = await detail(db, work.slug, params, base, false);
  assert.ok(display.assets.filter(a => a.role === "image").every(a => !a.url && a.sha256));
  assert.ok(display.assets.find(a => a.role === "preview").url.startsWith(base + "/previews/"));
  assert.doesNotMatch(JSON.stringify(display), /X-Amz-|originals\/|downloads\//);
  Object.assign(process.env, env);
  db.sql.exec("UPDATE wallpapers SET status='archived'");
  await assert.rejects(detail(db, work.slug, params, base), { status: 404 });
  await assert.rejects(browserDownload(db, work.slug, selected, base), { status: 404 });
  const archived = await library(db, new URLSearchParams(), base);
  assert.ok(archived.items[0].assets.find(a => a.role === "image").url.includes("X-Amz-Signature"));
  await publish(db, { ...work, assets: [work.assets[0], small] });
  assert.equal(db.sql.prepare("SELECT COUNT(*) AS n FROM retired_assets WHERE object_key LIKE 'originals/%'").get().n, 0);
});

test("Agent 令牌默认关闭，拒绝网页会话、发布令牌和错误权限配置", t => {
  const previous = { ...process.env };
  t.after(() => { process.env = previous; });
  const token = "t".repeat(40);
  const request = new Request("https://site.test", { headers: { Authorization: "Bearer " + token } });
  delete process.env.AGENT_ADMIN_TOKEN;
  delete process.env.AGENT_ADMIN_SCOPES;
  assert.throws(() => authorizeAgent(request), { status: 503 });
  process.env.PUBLISH_TOKEN = token;
  process.env.AGENT_ADMIN_TOKEN = token;
  assert.throws(() => authorizeAgent(request), { status: 503 });
  process.env.PUBLISH_TOKEN = "p".repeat(40);
  assert.throws(() => authorizeAgent(new Request(request.url, { headers: { Cookie: "yunyu=" + token,
    Authorization: "Bearer " + process.env.PUBLISH_TOKEN } })), { status: 401 });
  const scopes = authorizeAgent(request);
  assert.deepEqual([...scopes], ["wallpaper:read"]);
  assert.throws(() => requireScope(scopes, "wallpaper:write"), { status: 403 });
  process.env.AGENT_ADMIN_SCOPES = "wallpaper:read,unknown";
  assert.throws(() => authorizeAgent(request), { status: 503 });
  process.env.AGENT_ADMIN_SCOPES = "wallpaper:read,wallpaper:write";
  requireScope(authorizeAgent(request), "wallpaper:write");
});

test("Agent 只读查询不签名，草稿权限无法上架、改动已公开内容或删图", async t => {
  const db = fixture(t);
  const work = { ...item, assets: item.assets.slice(0, 2) };
  db.upload(work);
  const read = new Set(["wallpaper:read"]);
  const write = new Set([...read, "wallpaper:write"]);
  const publishScopes = new Set([...write, "wallpaper:publish"]);
  const group = { action: "saveGroup", kind: "categories", id: "nature", name: "自然", order: 1, visible: true };
  await assert.rejects(agentCommand(db, group, write), { status: 403 });
  await agentCommand(db, group, new Set([...read, "group:write"]));
  const create = { action: "create", item: work, tags: [], collections: [], status: "draft" };
  await assert.rejects(agentCommand(db, create, read), { status: 403 });
  await assert.rejects(agentCommand(db, { ...create, status: "published" }, write), { status: 403 });
  await agentCommand(db, create, write);
  const params = new URLSearchParams({ id: work.slug });
  const before = await agentLibrary(db, params, read);
  assert.equal(before.stats.draft, 1);
  assert.equal(before.items[0].assets.some(a => "url" in a || "object_key" in a), false);
  assert.equal((await agentLibrary(db, new URLSearchParams({ id: "other" }), read)).matched, 0);
  const { db_id, updated_at_ms } = before.items[0];
  const version = { db_id, updated_at_ms };
  const edit = { action: "edit", id: work.slug, title: "新标题", category: "nature", tags: [], collections: [],
    source_type: "ai", status: "draft", version };
  await assert.rejects(agentCommand(db, { ...edit, version: undefined }, write), { status: 400 });
  await assert.rejects(agentCommand(db, { ...edit, status: "published" }, write), { status: 400 });
  await assert.rejects(agentCommand(db, { action: "delete", id: work.slug, ...version }, write), { status: 403 });
  await agentCommand(db, edit, write);
  await assert.rejects(agentCommand(db, edit, write), { status: 409 });
  await assert.rejects(changeLibrary(db, { ...edit, title: "过期写入" }), { status: 409 });
  const current = (await agentLibrary(db, params, read)).items[0];
  assert.equal(current.title, "新标题");
  const change = { action: "changeStatus", id: work.slug, status: "published" };
  await assert.rejects(agentCommand(db, change, publishScopes), { status: 400 });
  const update = { ...change, version: { db_id, updated_at_ms: current.updated_at_ms } };
  await assert.rejects(agentCommand(db, update, write), { status: 403 });
  await agentCommand(db, update, publishScopes);
  const published = (await agentLibrary(db, params, read)).items[0];
  await assert.rejects(agentCommand(db, { ...edit, status: "published",
    version: { db_id, updated_at_ms: published.updated_at_ms } }, write), { status: 403 });
  await assert.rejects(agentCommand(db, { action: "organize", id: work.slug, db_id,
    updated_at_ms: published.updated_at_ms, tags: [], collections: [], category: "nature" }, write), { status: 403 });
});

test("旧视频补片只追加合格预览，保留原件、状态与所有既有资源，并拒绝过期提交", async t => {
  const db = fixture(t);
  db.upload(item);
  await publish(db, item);
  const before = db.sql.prepare("SELECT * FROM wallpapers").get();
  const assets = db.sql.prepare("SELECT * FROM wallpaper_assets ORDER BY id").all();
  const preview = { ...video, role: "video_preview", variant: "p720", width: 1280, height: 720,
    sha256: "b".repeat(64), video_codec: "avc" };
  const command = { action: "addVideoPreview", id: item.slug, db_id: before.id,
    updated_at_ms: before.updated_at_ms, video_sha256: video.sha256, preview };
  await assert.rejects(changeLibrary(db, command), /预览片不存在/);
  await assert.rejects(changeLibrary(db, { ...command, video_sha256: "c".repeat(64) }), /原片与当前/);
  await assert.rejects(changeLibrary(db, { ...command, preview: { ...preview, sha256: video.sha256 } }), /不能用原片/);
  for (const invalid of [{ role: "video" }, { width: 1920 }, { size_bytes: 2097153 }, { duration_ms: 9000 }, { target: "phone" }]) {
    await assert.rejects(changeLibrary(db, { ...command, preview: { ...preview, ...invalid } }), { name: "ZodError" });
  }
  db.upload({ ...item, assets: [preview] });
  await assert.rejects(agentCommand(db, command, new Set(["wallpaper:read", "wallpaper:write", "wallpaper:publish"])),
    { name: "ZodError" });
  await changeLibrary(db, command);
  const after = db.sql.prepare("SELECT * FROM wallpapers").get();
  assert.ok(after.updated_at_ms > before.updated_at_ms);
  assert.deepEqual({ ...after, updated_at_ms: before.updated_at_ms }, { ...before });
  assert.deepEqual(db.sql.prepare("SELECT * FROM wallpaper_assets WHERE role<>'video_preview' ORDER BY id").all(), assets);
  assert.equal(db.sql.prepare("SELECT sha256 FROM wallpaper_assets WHERE role='video_preview'").get().sha256, preview.sha256);
  const publicWork = await detail(db, item.slug, new URLSearchParams("target=desktop"), base);
  const clip = publicWork.assets.find(a => a.role === "video_preview");
  assert.equal(clip.sha256, preview.sha256);
  assert.match(clip.url, /video_preview\/p720-/);
  assert.notEqual(clip.url, publicWork.assets.find(a => a.role === "video").url);
  await assert.rejects(changeLibrary(db, command), { status: 409 });
  await assert.rejects(changeLibrary(db, { ...command, updated_at_ms: after.updated_at_ms }), /已有预览片/);
});

/** 以当前数据库版本制作仅含一个设备的静态追加命令。 */
function targetCommand(db, target, digit) {
  const { id: db_id, updated_at_ms } = db.sql.prepare("SELECT id,updated_at_ms FROM wallpapers WHERE slug='hills'").get();
  const original = { ...file, sha256: digit.repeat(64) };
  const image = { ...photo, ...original, target };
  return { action: "addTarget", id: item.slug, db_id, updated_at_ms, target, original,
    assets: [{ ...image, role: "thumbnail", variant: "small" }, image] };
}

test("网页与 Agent 依次追加手机和平板，保持桌面编号、原件、时间、状态和关联", async t => {
  const db = fixture(t);
  const work = { ...item, description: "保留", dominant_color: "#88ccff", assets: item.assets.slice(0, 2) };
  db.upload(work);
  await publish(db, work);
  for (const kind of ["tags", "collections"]) {
    await changeLibrary(db, { action: "saveGroup", kind, id: "sky", name: "天空", visible: true, order: 0 });
  }
  const { id, db_id, updated_at_ms } = targetCommand(db, "phone", "b");
  await changeLibrary(db, { action: "organize", id, db_id, updated_at_ms, tags: ["sky"], collections: ["sky"] });
  const before = db.sql.prepare("SELECT * FROM wallpapers").get();
  const desktop = db.sql.prepare("SELECT * FROM wallpaper_assets WHERE target='desktop' ORDER BY id").all();
  const phone = targetCommand(db, "phone", "b");
  await assert.rejects(changeLibrary(db, phone), { status: 409 });
  db.upload({ slug: id, ...phone });
  await changeLibrary(db, phone);
  await assert.rejects(changeLibrary(db, phone), { status: 409 });
  await assert.rejects(changeLibrary(db, targetCommand(db, "phone", "c")), /已有版本/);
  const tablet = targetCommand(db, "tablet", "c");
  db.upload({ slug: id, ...tablet });
  const write = new Set(["wallpaper:read", "wallpaper:write"]);
  await assert.rejects(agentCommand(db, tablet, write), { status: 403 });
  await agentCommand(db, tablet, new Set([...write, "wallpaper:publish"]));
  const after = db.sql.prepare("SELECT * FROM wallpapers").get();
  assert.ok(after.updated_at_ms > before.updated_at_ms);
  assert.deepEqual({ ...after, updated_at_ms: before.updated_at_ms }, { ...before });
  assert.deepEqual(db.sql.prepare("SELECT * FROM wallpaper_assets WHERE target='desktop' ORDER BY id").all(), desktop);
  assert.equal(db.sql.prepare("SELECT COUNT(*) AS n FROM retired_assets").get().n, 0);
  const [saved] = (await library(db, new URLSearchParams({ id }), base)).items;
  assert.deepEqual(saved.tags, ["sky"]);
  assert.deepEqual(saved.collections, ["sky"]);
  for (const [target, hash] of [["desktop", file.sha256], ["phone", phone.original.sha256], ["tablet", tablet.original.sha256]]) {
    const result = await detail(db, id, new URLSearchParams({ target }), base);
    assert.equal(result.assets.length, 2);
    assert.ok(result.assets.every(a => a.sha256 === hash && a.url.includes("/" + target + "/")));
  }
});

test("追加拒绝混合设备、缺图、视频、越权字段及对象核验期间发生的并发编辑", async t => {
  const db = fixture(t);
  db.upload(item);
  await publish(db, item);
  const phone = targetCommand(db, "phone", "b");
  db.upload({ slug: item.slug, ...phone });
  for (const patch of [{ status: "draft" }, { title: "改名" }, { target: "tablet" }, { assets: [phone.assets[0]] },
    { assets: [...phone.assets, ...item.assets] }, { assets: [...phone.assets, { ...video, target: "phone" }] },
    { assets: [...phone.assets, phone.assets[1]] }, { original: { ...file, mime_type: "video/mp4" } }]) {
    await assert.rejects(changeLibrary(db, { ...phone, ...patch }), { name: "ZodError" });
  }
  await assert.rejects(changeLibrary(db, { ...phone, original: file }), { status: 409 });
  const racing = { ...db, async batch(statements) {
    db.sql.exec("UPDATE wallpapers SET updated_at_ms=updated_at_ms+1,title='并发修改'");
    await db.batch(statements);
  } };
  await assert.rejects(changeLibrary(racing, phone), { status: 409 });
  assert.equal(db.sql.prepare("SELECT title FROM wallpapers").get().title, "并发修改");
  assert.equal(db.sql.prepare("SELECT COUNT(*) AS n FROM wallpaper_assets").get().n, item.assets.length);
});

test("单桶追加复用各自原件，草稿和下架作品不自动发布", async t => {
  const previous = process.env.R2_BUCKET;
  process.env.R2_BUCKET = "test-bucket";
  t.after(() => { if (previous === undefined) delete process.env.R2_BUCKET; else process.env.R2_BUCKET = previous; });
  const db = fixture(t);
  const desktop = { ...item, assets: item.assets.slice(0, 2) };
  db.upload(desktop);
  await publish(db, desktop);
  for (const [status, target, digit] of [["draft", "phone", "b"], ["archived", "tablet", "c"]]) {
    db.sql.prepare("UPDATE wallpapers SET status=?").run(status);
    const command = targetCommand(db, target, digit);
    db.upload({ slug: item.slug, ...command });
    await agentCommand(db, command, new Set(["wallpaper:read", "wallpaper:write"]));
    const row = db.sql.prepare("SELECT object_key FROM wallpaper_assets WHERE target=? AND role='image'").get(target);
    assert.equal(row.object_key, originalKey(item.slug, command.original));
    assert.equal(db.sql.prepare("SELECT status FROM wallpapers").get().status, status);
    assert.equal((await list(db, new URLSearchParams({ target }), base)).items.length, 0);
  }
});
