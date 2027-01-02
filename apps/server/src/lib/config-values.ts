/** 支持的平台只在此处登记，配置项还须单独声明适用范围。 */
export const platformNames = { macos: "macOS", web: "网站", windows: "Windows", ios: "iOS", android: "Android" };
/** 统一接口认可的平台标识，具体配置只选取已支持的客户端。 */
export type Platform = keyof typeof platformNames;
/** 可直接序列化的配置值，是否允许 null 由字段声明决定。 */
export type ConfigValue = boolean | number | string | null | ConfigValue[] | { [key: string]: ConfigValue };

/** 管理页只广播已保存的键，各业务模块自行决定如何刷新。 */
export function configChanged(key: string) {
  return "yunyu-config-changed:" + key;
}

/** 表单和服务端共享字段定义。对象只允许已登记的属性，数组按元素定义逐一检查。 */
export type ConfigField = { label: string; nullable?: boolean } & (
  | { type: "boolean" }
  | { type: "number"; min?: number; max?: number; integer?: boolean }
  | { type: "string"; maxLength?: number }
  | { type: "array"; items: ConfigField }
  | { type: "object"; fields: Record<string, ConfigField> }
);

/** 缺少平台或对象属性表示继承，显式的 false、0、空字符串和数组仍是有效值。 */
export type ConfigValues = {
  default_value: ConfigValue;
  platform_values: Partial<Record<Platform, ConfigValue>>;
};

/** 客户端只能编辑值，字段结构、平台范围和版本由服务端提供。 */
export type ConfigItem = ConfigValues & {
  config_key: string; config_name: string; config_group: string; description: string;
  value_type: ConfigField["type"]; version: number; updated_at_ms: number;
  schema: ConfigField; platforms: Platform[];
};

/** 排除数组和空值，避免把非对象误当作可递归合并的配置。 */
export function isObject(value: unknown): value is Record<string, ConfigValue> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/** 对已校验的对象做非破坏性递归合并。数组整体替换，未指定的属性继续使用默认值。 */
export function mergeConfig(base: ConfigValue, patch: ConfigValue | undefined): ConfigValue {
  if (patch === undefined) return base;
  if (!isObject(base) || !isObject(patch)) return patch;
  const result = { ...base };
  for (const [key, value] of Object.entries(patch)) {
    result[key] = Object.hasOwn(base, key) ? mergeConfig(base[key], value) : value;
  }
  return result;
}

/** 返回指定平台的最终值，供管理页预览和公开接口共同使用。 */
export function effectiveValue(values: ConfigValues, platform: Platform) {
  return mergeConfig(values.default_value, values.platform_values[platform]);
}

/** 按字段定义检查完整配置或部分覆盖值，始终给出定位到属性的错误。 */
function checkField(schema: ConfigField, value: unknown, path: string, partial: boolean) {
  if (value === null && schema.nullable) return;
  switch (schema.type) {
    case "boolean":
      if (typeof value !== "boolean") throw new Error(path + " 必须是布尔值");
      break;
    case "number":
      if (typeof value !== "number" || !Number.isFinite(value)) throw new Error(path + " 必须是有限数字");
      if (schema.integer && !Number.isSafeInteger(value)) throw new Error(path + " 必须是整数");
      if (schema.min !== undefined && value < schema.min) throw new Error(path + " 不能小于 " + schema.min);
      if (schema.max !== undefined && value > schema.max) throw new Error(path + " 不能大于 " + schema.max);
      break;
    case "string":
      if (typeof value !== "string") throw new Error(path + " 必须是字符串");
      if (schema.maxLength !== undefined && value.length > schema.maxLength) throw new Error(path + " 超过长度限制");
      break;
    case "array":
      if (!Array.isArray(value)) throw new Error(path + " 必须是数组");
      value.forEach((item, i) => checkField(schema.items, item, path + "[" + i + "]", false));
      break;
    case "object":
      if (!isObject(value)) throw new Error(path + " 必须是对象");
      for (const key of Object.keys(value)) {
        if (!Object.hasOwn(schema.fields, key)) throw new Error(path + " 包含未注册字段 " + key);
      }
      for (const [key, child] of Object.entries(schema.fields)) {
        if (Object.hasOwn(value, key)) checkField(child, value[key], path + "." + key, partial);
        else if (!partial) throw new Error(path + " 缺少字段 " + key);
      }
  }
}

/** 校验默认值、各平台差异和合并后的完整结构，拒绝编辑权限之外的键。 */
export function validateValues(schema: ConfigField, platforms: readonly Platform[], input: unknown): ConfigValues {
  if (!isObject(input) || !Object.hasOwn(input, "default_value") || !isObject(input.platform_values)
    || Object.keys(input).length !== 2) throw new Error("需要 default_value 和 platform_values 两个字段");
  const base = input.default_value;
  checkField(schema, base, "默认值", false);
  for (const [platform, patch] of Object.entries(input.platform_values)) {
    if (!platforms.includes(platform as Platform)) throw new Error("不支持的平台 " + platform);
    checkField(schema, patch, platform, true);
    checkField(schema, mergeConfig(base, patch), platform, false);
  }
  return { default_value: base, platform_values: input.platform_values };
}
