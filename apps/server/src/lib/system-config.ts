import { z } from "zod";
import { ApiError } from "./catalog.ts";
import type { CatalogStore } from "./database";
import { effectiveValue, platformNames, validateValues, type ConfigField, type ConfigItem, type Platform } from "./config-values.ts";

/** 明确声明公开范围和允许的字段，表内新增行不会自动成为公开配置。 */
type Definition = { platforms: Platform[]; publish: boolean; schema: ConfigField };
const registry = new Map<string, Definition>([
  ["customer_support", {
    platforms: ["macos", "web"], publish: true,
    schema: { type: "object", label: "在线客服", fields: { enabled: { type: "boolean", label: "显示客服入口" } } },
  }],
]);

/** 数据库存 JSON 文本，PostgreSQL 的毫秒时间戳可能使用字符串返回。 */
type Row = Pick<ConfigItem, "config_key" | "config_name" | "config_group" | "description" | "value_type" | "version"> & {
  default_value: string; platform_values: string; updated_at_ms: number | string;
};

const columns = "config_key,config_name,config_group,description,value_type,default_value,platform_values,version,updated_at_ms";

/** 对数据库内容再次校验，避免手工写入的内部参数被传到客户端。 */
function decode(row: Row, definition: Definition): ConfigItem {
  const { schema, platforms } = definition;
  try {
    if (row.value_type !== schema.type) throw new Error();
    const values = validateValues(schema, platforms, {
      default_value: JSON.parse(row.default_value), platform_values: JSON.parse(row.platform_values),
    });
    return { ...row, ...values, updated_at_ms: Number(row.updated_at_ms), schema, platforms };
  } catch {
    throw new ApiError(503, "配置数据异常，请检查 " + row.config_key);
  }
}

/** 管理端和公开端各读取一次，公开端仅解析获准在当前平台发布的配置。 */
export async function listConfigs(db: CatalogStore, platform?: Platform) {
  const rows = await db.query<Row>(["SELECT " + columns + " FROM system_config ORDER BY sort_order,config_key"]);
  const items: ConfigItem[] = [];
  for (const row of rows) {
    const definition = registry.get(row.config_key);
    if (!definition || (platform && (!definition.publish || !definition.platforms.includes(platform)))) continue;
    items.push(decode(row, definition));
  }
  return items;
}

/** 旧版客服接口按唯一键查询，避免依赖其他模块的配置内容。 */
export async function getConfig(db: CatalogStore, key: string) {
  const definition = registry.get(key);
  if (!definition) throw new ApiError(404, "配置未注册");
  const [row] = await db.query<Row>(["SELECT " + columns + " FROM system_config WHERE config_key=?", key]);
  if (!row) throw new ApiError(503, "配置尚未初始化");
  return decode(row, definition);
}

/** 只投影平台最终值，不返回其他平台、管理字段或未注册的条目。 */
export async function publicConfig(db: CatalogStore, params: URLSearchParams) {
  const platform = params.get("platform");
  if (!platform || !Object.hasOwn(platformNames, platform) || params.getAll("platform").length !== 1) {
    throw new ApiError(400, "请选择有效的平台");
  }
  const target = platform as Platform;
  const items = await listConfigs(db, target);
  return Object.fromEntries(items.map(item => [item.config_key, effectiveValue(item, target)]));
}

const edit = z.strictObject({
  config_key: z.string().min(1).max(100), version: z.number().int().positive(),
  default_value: z.unknown(), platform_values: z.unknown(),
});

/** 两个 JSON 字段和版本在一条语句中提交，禁止旧表单静默覆盖其他人的更新。 */
export async function saveConfig(db: CatalogStore, data: unknown) {
  const { config_key, version, ...input } = edit.parse(data);
  const definition = registry.get(config_key);
  if (!definition) throw new ApiError(404, "配置未注册");
  let values;
  try {
    values = validateValues(definition.schema, definition.platforms, input);
  } catch (error) {
    throw new ApiError(400, error instanceof Error ? error.message : "配置值无效");
  }
  const [row] = await db.query<Row>([
    `UPDATE system_config SET default_value=?,platform_values=?,version=version+1,updated_at_ms=?
     WHERE config_key=? AND version=? AND value_type=? RETURNING ${columns}`,
    JSON.stringify(values.default_value), JSON.stringify(values.platform_values), Date.now(),
    config_key, version, definition.schema.type,
  ]);
  if (!row) throw new ApiError(409, "配置已变更，请重新读取后再编辑", "CONFIG_CONFLICT");
  return decode(row, definition);
}
