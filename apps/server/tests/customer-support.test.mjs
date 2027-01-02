import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { runInNewContext } from "node:vm";
import { DatabaseSync } from "node:sqlite";
import { supportVisibility, updateSupport } from "../src/lib/customer-support.ts";
import { readSupport, supportChanged, watchWebSupport } from "../src/lib/support-client.ts";
import { setImmediate as flush } from "node:timers/promises";

const html = await readFile(new URL("../public/support/chat.html", import.meta.url), "utf8");
const script = html.match(/<script type="module">([\s\S]+?)<\/script>/)[1];
const sample = "https://trtc.io/knocket-sdk/sdk.js?identifier=example&type=web&autoShow=false&v=123";
const configURL = new URL("../public/support/knocket.json", import.meta.url);

test("网站先查开关再挂载，切回页面不重复打开，迟到的响应不能复活已关闭的按钮", async t => {
  const events = [];
  const queries = [];
  globalThis.window = new EventTarget();
  globalThis.document = new EventTarget();
  t.after(() => { delete globalThis.window; delete globalThis.document; });
  t.mock.method(globalThis, "fetch", (url, options) => {
    const reply = Promise.withResolvers();
    queries.push({ url, options, ...reply });
    return reply.promise;
  });
  const stop = watchWebSupport(visible => events.push(visible));
  assert.deepEqual(events, []);
  assert.equal(queries[0].url, "/api/v1/config?platform=web");
  assert.equal(queries[0].options.credentials, "omit");
  document.dispatchEvent(new Event("visibilitychange"));
  assert.equal(queries[0].options.signal.aborted, true);
  queries[1].resolve(Response.json({ customer_support: { enabled: false } }));
  queries[0].resolve(Response.json({ customer_support: { enabled: true } }));
  await flush();
  assert.deepEqual(events, []);
  window.dispatchEvent(new Event(supportChanged));
  queries[2].resolve(Response.json({ customer_support: { enabled: true } }));
  await flush();
  window.contactWidget = { hide: () => events.push("hide"), show: () => events.push("show") };
  for (const web of [true, false, true]) {
    document.dispatchEvent(new Event("visibilitychange"));
    queries.at(-1).resolve(Response.json({ customer_support: { enabled: web } }));
    await flush();
  }
  assert.deepEqual(events, [true, false, "hide", true, "show"]);
  stop();
  window.dispatchEvent(new Event(supportChanged));
  assert.equal(queries.length, 6);
  assert.equal(window.ContactWidgetOnReady, undefined);
});

test("网站拒绝不完整或类型错误的开关，不把字符串 false 当作启用", async t => {
  t.mock.method(globalThis, "fetch", async () => Response.json({ web: "false", macos: true }));
  await assert.rejects(readSupport(new AbortController().signal), /设置异常/);
});

test("默认双端可见，开关独立持久化，拒绝无效平台、非布尔值和脚本注入", async t => {
  const sql = new DatabaseSync(":memory:");
  t.after(() => sql.close());
  sql.exec(await readFile(new URL("../db/migrations/0005_customer_support.sql", import.meta.url), "utf8"));
  sql.exec(await readFile(new URL("../db/migrations/0006_system_config.sql", import.meta.url), "utf8"));
  const db = {
    /** 通过 SQLite 执行统一配置更新和回读。 */
    async query([statement, ...params]) { return sql.prepare(statement).all(...params); },
  };
  assert.deepEqual(await supportVisibility(db), { web: true, macos: true });
  for (const [platform, enabled, web, macos] of [
    ["web", false, false, true], ["macos", false, false, false],
    ["web", true, true, false], ["macos", true, true, true],
  ]) {
    assert.deepEqual(await updateSupport(db, { platform, enabled }), { web, macos });
    assert.deepEqual(await supportVisibility(db), { web, macos });
  }
  for (const data of [{ platform: "all", enabled: false }, { platform: "web", enabled: "false" },
    { platform: "macos", enabled: false, scriptURL: sample }, null]) {
    await assert.rejects(updateSupport(db, data), { name: "ZodError" });
  }
  assert.deepEqual(await supportVisibility(db), { web: true, macos: true });
  sql.exec("DELETE FROM system_config");
  await assert.rejects(supportVisibility(db), { status: 503 });
});

/** 在独立上下文中运行随包入口，模拟 WebKit、定时器和官方 SDK，不联网。 */
async function launch(scriptURL, bundled = true) {
  const config = { scriptURL };
  const action = { hidden: true };
  const status = {};
  const calls = [];
  const scripts = [];
  const window = { contactWidget: {
    hideFloat: () => calls.push("hideFloat"),
    open: () => calls.push("open"),
  } };
  const location = { pathname: "/support/chat.html", search: "?identifier=other&visitorId=other",
    reload: () => calls.push("reload") };
  let timeout;
  const context = {
    URL, atob, AbortSignal, window, location,
    history: { replaceState: (_, __, path) => calls.push(path) },
    document: {
      body: { dataset: bundled ? { config: btoa(JSON.stringify(config)) } : {} },
      querySelector: key => key === "button" ? action : status,
      createElement: () => ({}),
      head: { append: tag => scripts.push(tag) },
    },
    setTimeout: callback => { timeout = callback; },
    clearTimeout: () => { timeout = undefined; },
  };
  await runInNewContext(script, context);
  return { window, calls, scripts, status, action, expire: () => timeout?.() };
}

test("直接访问静态文件不加载脚本，Mac 保留完整版本参数，收到 ready 后打开聊天", async () => {
  assert.equal((await launch(sample, false)).scripts.length, 0);
  const { scriptURL } = JSON.parse(await readFile(configURL, "utf8"));
  for (const address of [sample, scriptURL]) {
    const { window, calls, scripts, action, expire } = await launch(address);
    assert.deepEqual(calls, ["/support/chat.html"]);
    assert.equal(scripts.length, 1);
    assert.equal(scripts[0].src, address);
    assert.equal(scripts[0].async, true);
    window.ContactWidgetOnReady();
    expire();
    assert.equal(action.textContent, "继续对话");
    action.onclick();
    assert.deepEqual(calls.slice(-4), ["hideFloat", "open", "hideFloat", "open"]);
    assert.equal(scripts.length, 1);
  }
});

test("空配置、错误来源、重复标识或额外参数都不能引入脚本", async () => {
  for (const url of ["", "javascript:alert(1)", sample.replace("https:", "http:"),
    sample.replace("trtc.io", "trtc.io.example.com"), sample.replace("example", ""),
    sample + "&identifier=other", sample + "&v=2", sample.replace("v=123", "v=x"),
    sample + "&token=secret", sample + "#fragment"]) {
    assert.equal((await launch(url)).scripts.length, 0);
  }
});

test("断网、SDK 接口缺失和超时允许重试，迟到的回调不覆盖错误", async () => {
  for (const failure of ["offline", "incompatible", "timeout"]) {
    const { window, scripts, action, calls, expire } = await launch(sample);
    const ready = window.ContactWidgetOnReady;
    if (failure === "offline") scripts[0].onerror();
    if (failure === "incompatible") window.contactWidget = {};
    if (failure === "timeout") expire();
    ready();
    assert.equal(action.hidden, false);
    assert.equal(action.textContent, "重试");
    action.onclick();
    assert.equal(calls.at(-1), "reload");
    assert.equal(calls.includes("open"), false);
  }
});
