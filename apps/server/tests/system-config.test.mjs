import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";
import { effectiveValue, mergeConfig, validateValues } from "../src/lib/config-values.ts";
import { getConfig, listConfigs, publicConfig, saveConfig } from "../src/lib/system-config.ts";
import { supportVisibility, updateSupport } from "../src/lib/customer-support.ts";

/** 在旧版表设置任意开关后升级，执行与 D1 相同的 SQL。 */
function setup(t, web = 1, macos = 1) {
  const sql = new DatabaseSync(":memory:");
  t.after(() => sql.close());
  for (const name of ["0005_customer_support", "0006_system_config"]) {
    sql.exec(readFileSync(new URL("../db/migrations/" + name + ".sql", import.meta.url), "utf8"));
    if (name.startsWith("0005")) sql.prepare("UPDATE customer_support SET web=?, macos=?").run(web, macos);
  }
  return {
    sql,
    /** 使用真实参数绑定检查版本控制和返回值。 */
    async query([statement, ...params]) { return sql.prepare(statement).all(...params); },
  };
}

/** 按公开接口的查询参数获取平台最终值。 */
function read(db, platform) {
  return publicConfig(db, new URLSearchParams({ platform }));
}

test("0006 迁移保留旧表所有开关组合，管理列表只有一行，平台读取相互独立", async t => {
  for (const web of [0, 1]) for (const macos of [0, 1]) {
    const db = setup(t, web, macos);
    const items = await listConfigs(db);
    assert.equal(items.length, 1);
    assert.equal(items[0].version, 1);
    assert.equal(items[0].config_key, "customer_support");
    assert.deepEqual(await supportVisibility(db), { web: !!web, macos: !!macos });
    assert.deepEqual(await read(db, "web"), { customer_support: { enabled: !!web } });
    assert.deepEqual(await read(db, "macos"), { customer_support: { enabled: !!macos } });
    assert.deepEqual(await read(db, "ios"), {});
  }
});

test("对象递归合并，数组整体替换，缺省属性继承，合法的空值不丢失", () => {
  const schema = { type: "object", fields: {
    title: { type: "string", maxLength: 20 },
    list: { type: "array", items: { type: "number" } },
    note: { type: "string", nullable: true },
    flags: { type: "object", fields: {
      limit: { type: "number", min: 0, max: 9, integer: true }, enabled: { type: "boolean" }, inherited: { type: "boolean" },
    } },
  } };
  const defaults = { title: "原值", list: [1, 2], note: "备注", flags: { limit: 5, enabled: true, inherited: true } };
  const patch = { title: "", list: [], note: null, flags: { limit: 0, enabled: false } };
  const values = validateValues(schema, ["macos", "web"], { default_value: defaults, platform_values: { web: patch } });
  assert.deepEqual(effectiveValue(values, "web"), { ...patch, flags: { ...patch.flags, inherited: true } });
  assert.equal(effectiveValue(values, "macos").flags.limit, 5);
  assert.deepEqual(mergeConfig([1, 2], [3]), [3]);
  for (const invalid of [{ list: ["1"] }, { flags: { limit: -1 } }, { flags: { limit: 1.5 } },
    { flags: { limit: 10 } }, { flags: null }, { title: "x".repeat(21) }, { flags: { unknown: true } }]) {
    assert.throws(() => validateValues(schema, ["web"], { default_value: defaults, platform_values: { web: invalid } }));
  }
});

test("基本类型和数组也可直接用作整个配置值", () => {
  for (const [schema, base, override] of [
    [{ type: "number" }, 8, 0], [{ type: "boolean" }, true, false], [{ type: "string" }, "文字", ""],
    [{ type: "array", items: { type: "string" } }, ["a", "b"], []],
  ]) {
    const values = validateValues(schema, ["web"], { default_value: base, platform_values: { web: override } });
    assert.deepEqual(effectiveValue(values, "web"), override);
    assert.deepEqual(effectiveValue(values, "macos"), base);
  }
});

test("删除覆盖恢复继承，旧开关和统一表共享版本，不允许旧表单覆盖已保存值", async t => {
  const db = setup(t);
  const edit = { config_key: "customer_support", version: 1, default_value: { enabled: true }, platform_values: { web: { enabled: false } } };
  const saved = await saveConfig(db, edit);
  assert.equal(saved.version, 2);
  assert.deepEqual(await supportVisibility(db), { macos: true, web: false });
  await assert.rejects(saveConfig(db, edit), { status: 409, code: "CONFIG_CONFLICT" });
  await updateSupport(db, { platform: "macos", enabled: false });
  await assert.rejects(saveConfig(db, { ...edit, version: 2 }), { status: 409 });
  assert.deepEqual(await supportVisibility(db), { macos: false, web: false });
  assert.deepEqual({ ...db.sql.prepare("SELECT web, macos FROM customer_support").get() }, { web: 1, macos: 1 });
  assert.deepEqual((await getConfig(db, edit.config_key)).default_value, { enabled: true });
  await saveConfig(db, { ...edit, version: 3, platform_values: {} });
  assert.deepEqual(await supportVisibility(db), { macos: true, web: true });
});

test("数据库拒绝重复键、无效 JSON 和非法版本，空对象继承默认值", async t => {
  const db = setup(t);
  assert.throws(() => db.sql.exec(`INSERT INTO system_config
    (config_key,config_name,config_group,value_type,default_value,created_at_ms,updated_at_ms)
    VALUES ('customer_support','重复项','测试','object','{}',0,0)`), /UNIQUE/);
  for (const assignment of ["default_value='invalid'", "platform_values='[]'", "value_type='other'", "version=0"]) {
    assert.throws(() => db.sql.exec("UPDATE system_config SET " + assignment), /CHECK/);
  }
  const data = { config_key: "customer_support", version: 1, default_value: { enabled: true }, platform_values: { web: {} } };
  await saveConfig(db, data);
  assert.deepEqual(await supportVisibility(db), { web: true, macos: true });
  await saveConfig(db, { ...data, version: 2, default_value: { enabled: false } });
  assert.deepEqual(await supportVisibility(db), { web: false, macos: false });
});

test("不公开未注册的行，不允许注入脚本、任意平台、额外字段或错误类型", async t => {
  const db = setup(t);
  db.sql.exec(`INSERT INTO system_config(config_key,config_name,config_group,value_type,default_value,created_at_ms,updated_at_ms)
    VALUES ('unknown','测试','内部','string','"internal"',0,0)`);
  assert.equal((await listConfigs(db)).length, 1);
  assert.deepEqual(await read(db, "web"), { customer_support: { enabled: true } });
  for (const raw of ["", "platform=all", "platform=web&platform=macos", "platform=constructor"]) {
    await assert.rejects(publicConfig(db, new URLSearchParams(raw)), { status: 400 });
  }
  const edit = { config_key: "customer_support", version: 1, default_value: { enabled: true }, platform_values: {} };
  for (const data of [{ default_value: {} }, { default_value: { enabled: "true" } }, { platform_values: [] },
    { platform_values: { ios: { enabled: true } } }, { platform_values: { web: { scriptURL: "extra" } } },
    { platform_values: JSON.parse('{"__proto__":{}}') }, { default_value: false }]) {
    await assert.rejects(saveConfig(db, { ...edit, ...data }), { status: 400 });
  }
  await assert.rejects(saveConfig(db, { ...edit, config_key: "unknown" }), { status: 404 });
  await assert.rejects(saveConfig(db, { ...edit, publish: true }), { name: "ZodError" });
  assert.equal((await getConfig(db, edit.config_key)).version, 1);
  db.sql.exec(`UPDATE system_config SET default_value='{"enabled":true,"internal":"x"}' WHERE config_key='customer_support'`);
  await assert.rejects(read(db, "web"), { status: 503 });
});
