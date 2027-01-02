import { z } from "zod";
import type { CatalogStore } from "./database";
import { effectiveValue, type ConfigItem } from "./config-values.ts";
import { getConfig, saveConfig } from "./system-config.ts";

/** 保留已发布客户端使用的双端开关响应。 */
export type SupportVisibility = { web: boolean; macos: boolean };

/** 客服配置由注册表验证，返回各端覆盖后的布尔值。 */
function visibility(item: ConfigItem): SupportVisibility {
  return {
    web: (effectiveValue(item, "web") as { enabled: boolean }).enabled,
    macos: (effectiveValue(item, "macos") as { enabled: boolean }).enabled,
  };
}

/** 旧接口与统一接口共用同一条配置，不再读取迁移前的快照。 */
export async function supportVisibility(db: CatalogStore) {
  return visibility(await getConfig(db, "customer_support"));
}

const change = z.strictObject({ platform: z.enum(["web", "macos"]), enabled: z.boolean() });

/** 兼容原有快捷开关，只修改该端的 enabled，并沿用版本检查保护并发编辑。 */
export async function updateSupport(db: CatalogStore, data: unknown) {
  const { platform, enabled } = change.parse(data);
  const { config_key, default_value, platform_values, version } = await getConfig(db, "customer_support");
  return visibility(await saveConfig(db, {
    config_key, default_value, version,
    platform_values: { ...platform_values, [platform]: { ...platform_values[platform] as object, enabled } },
  }));
}
