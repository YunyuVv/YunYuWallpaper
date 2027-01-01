import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import type { CatalogStore } from "./database";
import { ApiError } from "./catalog.ts";

const lifetime = 8 * 3600;
const cookie = process.env.NODE_ENV === "production" ? "__Host-yunyu" : "yunyu";

/** 只有同站页面可以提交管理操作，拒绝普通表单与跨站请求。 */
export function checkOrigin(request: Request) {
  const raw = request.headers.get("origin");
  const origin = raw && URL.canParse(raw) ? new URL(raw) : null;
  const local = origin && ["localhost", "127.0.0.1", "[::1]"].includes(origin.hostname);
  if (!origin || origin.origin !== raw || request.headers.get("x-yunyu-admin") !== "1" ||
      origin.host !== request.headers.get("host") ||
      (origin.protocol !== "https:" && !(local && origin.protocol === "http:"))) {
    throw new ApiError(403, "请从管理页面操作");
  }
}

/** 未启用时不会回退到 CLI 令牌。 */
function password() {
  const key = process.env.ADMIN_PASSWORD;
  if (!key || key.trim().length < 16) throw new ApiError(503, "管理后台未启用，请配置管理员密码");
  return key;
}

/** 轮换管理员密码后原有登录立即失效。 */
function fingerprint(token: string) {
  return createHmac("sha256", password()).update(token).digest("hex");
}

/** Cookie 只包含随机值，不保存管理员信息。 */
export function sessionCookie(token: string) {
  return cookie + "=" + token + "; HttpOnly; SameSite=Strict; Path=/; Max-Age=" +
    (token ? lifetime : 0) + (process.env.NODE_ENV === "production" ? "; Secure" : "");
}

/** 使用数据库原子计数，单账号五分钟内最多尝试十次。 */
export async function login(db: CatalogStore, value: unknown) {
  const expected = password();
  const now = Date.now();
  const cutoff = now - 300_000;
  const rows = await db.query([`UPDATE admin_access SET
    attempts=CASE WHEN window_ms<=? THEN 1 ELSE attempts+1 END,
    window_ms=CASE WHEN window_ms<=? THEN ? ELSE window_ms END
    WHERE id=1 AND (window_ms<=? OR attempts<10) RETURNING id`, cutoff, cutoff, now, cutoff]);
  if (!rows.length) throw new ApiError(429, "尝试次数过多，请五分钟后重试");
  const digest = (text: string) => createHash("sha256").update(text).digest();
  if (typeof value !== "string" || !timingSafeEqual(digest(expected), digest(value))) {
    throw new ApiError(401, "管理员密码错误");
  }
  const token = randomBytes(32).toString("hex");
  await db.batch([["UPDATE admin_access SET session_hash=?,expires_ms=?,attempts=0 WHERE id=1",
    fingerprint(token), now + lifetime * 1000]]);
  return token;
}

/** 每个请求重新校验会话，退出时仅撤销发起请求的会话。 */
export async function authenticate(request: Pick<Request, "headers">, db: CatalogStore, logout = false) {
  const token = request.headers.get("cookie")?.split(/;\s*/).find(part => part.startsWith(cookie + "="))?.split("=")[1];
  if (!token || !/^[a-f0-9]{64}$/.test(token)) throw new ApiError(401, "请登录");
  const hash = fingerprint(token);
  if (logout) {
    await db.batch([["UPDATE admin_access SET session_hash=NULL,expires_ms=0 WHERE session_hash=?", hash]]);
  } else if (!(await db.query(["SELECT id FROM admin_access WHERE session_hash=? AND expires_ms>?", hash, Date.now()])).length) {
    throw new ApiError(401, "登录已失效，请重新登录");
  }
}
