import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { parseEnv } from "node:util";

/** 开发端只提取指定令牌，不把后台密码和存储凭据装入 CLI 环境。 */
function localToken() {
  if (process.env.AGENT_ADMIN_TOKEN) return process.env.AGENT_ADMIN_TOKEN;
  try {
    return parseEnv(readFileSync(new URL("../../apps/server/.env.development.local", import.meta.url), "utf8")).AGENT_ADMIN_TOKEN;
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
}

/** 生产令牌独立于本地令牌。钥匙串按域名隔离，不把密钥打印到终端。 */
function productionToken(origin) {
  if (process.env.YUNYU_ADMIN_PROD_TOKEN) return process.env.YUNYU_ADMIN_PROD_TOKEN;
  if (process.platform === "darwin") {
    try {
      return execFileSync("/usr/bin/security", ["find-generic-password", "-s", "yunyu-wallpaper-admin",
        "-a", origin, "-w"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
    } catch { /* 缺少钥匙串条目时统一提示配置。 */ }
  }
}

/** 固定目标后再取令牌，限制本机地址、生产协议、重定向和超时。 */
export function adminClient(env = "local") {
  if (!["local", "prod"].includes(env)) throw new Error("--env 只能为 local 或 prod");
  const prod = env === "prod";
  const raw = prod ? process.env.YUNYU_ADMIN_PROD_URL : process.env.YUNYU_ADMIN_LOCAL_URL || "http://127.0.0.1:16666";
  if (!raw || !URL.canParse(raw)) throw new Error("请配置有效的 YUNYU_ADMIN_PROD_URL 或 YUNYU_ADMIN_LOCAL_URL");
  const url = new URL(raw);
  const loopback = ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname);
  if (url.username || url.password || url.pathname !== "/" || url.hash || url.search ||
      (prod ? url.protocol !== "https:" || loopback : !loopback || url.protocol !== "http:"))
    throw new Error("本地只允许回环 HTTP 根地址，正式环境只允许 HTTPS 根地址");
  const token = prod ? productionToken(url.origin) : localToken();
  if (!token || !/^[!-~]{32,256}$/.test(token)) throw new Error(prod
    ? "请在钥匙串或 YUNYU_ADMIN_PROD_TOKEN 配置正式令牌" : "请在本地开发环境设置 AGENT_ADMIN_TOKEN");

  /** 仅向指定服务的固定接口发送令牌，不重试写入，不回显非 JSON 错误页面。 */
  async function request(path, method, headers = {}, body) {
    const response = await fetch(url.origin + "/api/v1/agent/" + path, {
      method, headers: { ...headers, Authorization: "Bearer " + token }, body,
      redirect: "error", signal: AbortSignal.timeout(60000),
    });
    const data = await response.json().catch(() => null);
    if (!response.ok || !data) throw new Error(`HTTP ${response.status} ${data?.error ?? "请核对后台地址和部署版本"}`);
    return data;
  }
  /** 仅传已指定的过滤项，不把缺省值序列化成字符串。 */
  function list(filters = {}) {
    const params = new URLSearchParams(Object.entries(filters).filter(([, value]) => value !== undefined));
    return request("library?" + params, "GET");
  }
  /** 按 slug 精确读取当前作品，禁止用模糊标题选中写入目标。 */
  async function find(id) {
    const result = await list({ id });
    if (result.items.length !== 1 || result.items[0].id !== id) throw new Error("找不到作品 " + id);
    return result;
  }
  /** 发起原子业务命令，使用服务端的校验、权限和并发保护。 */
  function command(data) {
    return request("library", "POST", { "Content-Type": "application/json" }, JSON.stringify(data));
  }
  /** 上传原始字节和受限元数据，不向服务端传递本机路径。 */
  function upload(id, meta, bytes) {
    return request("upload", "PUT", { "Content-Type": meta.mime_type, "X-Yunyu-File": JSON.stringify({ id, meta }) }, bytes);
  }
  return { env, origin: url.origin, list, find, command, upload };
}

/** 写入前先向操作者说明缺少的权限，最终授权仍由服务端独立完成。 */
export function need(data, ...permissions) {
  for (const permission of permissions) if (!data.scopes.includes(permission)) throw new Error("缺少权限 " + permission);
}
