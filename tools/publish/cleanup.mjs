import { getPlatformProxy } from "wrangler";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { isPublicKey } from "../../apps/server/src/lib/manifest.ts";

/** 离线维护只处理从已登记作品撤下的分发文件，既不遍历桶，也不访问母版。 */
export async function cleanRetired(db, bucket, apply) {
  const unused = "NOT EXISTS (SELECT 1 FROM wallpaper_assets a WHERE a.object_key=retired_assets.object_key)";
  const { results } = await db.prepare("SELECT object_key,retired_at_ms FROM retired_assets WHERE " +
    unused + " ORDER BY retired_at_ms,object_key LIMIT 100").all();
  const keys = [];
  for (const { object_key: key, retired_at_ms: retired } of results) {
    if (!isPublicKey(key)) throw new Error("待清理记录含非法对象键");
    if (apply) {
      const match = "object_key=? AND retired_at_ms=? AND " + unused;
      if (!await db.prepare("SELECT 1 FROM retired_assets WHERE " + match).bind(key, retired).first()) continue;
      await bucket.delete(key);
      await db.prepare("DELETE FROM retired_assets WHERE " + match).bind(key, retired).run();
    }
    keys.push(key);
  }
  return keys;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [, , mode, flag, ...extra] = process.argv;
  if (mode !== "--local" || (flag && flag !== "--apply") || extra.length)
    throw new Error("用法 node tools/publish/cleanup.mjs --local [--apply]，执行前暂停写入并备份本地状态");
  const server = fileURLToPath(new URL("../../apps/server/", import.meta.url));
  const proxy = await getPlatformProxy({
    configPath: resolve(server, "wrangler.jsonc"), remoteBindings: false, envFiles: [],
    persist: { path: process.env.WALLPAPER_LOCAL_STATE || resolve(server, ".wrangler/state/v3") },
  });
  try {
    const keys = await cleanRetired(proxy.env.DB, proxy.env.PUBLIC_MEDIA, flag === "--apply");
    console.log(JSON.stringify({ mode: flag ? "已删除" : "仅预览", keys }, null, 2));
  } finally { await proxy.dispose(); }
}
