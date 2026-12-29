import { z } from "zod";
import { ApiError } from "./catalog.ts";
import type { CatalogStore } from "./database";

/** 表名必须来自当前库，页面只允许选择表与分页参数。 */
const query = z.strictObject({
  table: z.string().min(1).optional(),
  page: z.coerce.number().int().min(1).max(Number.MAX_SAFE_INTEGER / 100).default(1),
  size: z.enum(["20", "50", "100"]).default("20"),
});

/** SQL 标识符不能使用值占位符。只对目录查询返回的名称做标准双引号转义。 */
function identifier(name: string) {
  return '"' + name.replaceAll('"', '""') + '"';
}

/** 在 SQL 投影阶段替换凭据，避免把管理员会话摘要等原值发送到浏览器。 */
function projection(name: string) {
  const column = identifier(name);
  const sensitive = /password|passwd|secret|token|session_hash|api_key|private_key/i.test(name);
  return sensitive ? "'已隐藏' AS " + column : column;
}

/** 主键各列的序号用于复合主键分页。无主键时按数据库行标识排序。 */
type Column = { name: string; pk: number | null };

/** 仅读取当前应用所在模式的实体表，表为空时仍通过元数据提供列名。 */
export async function browseTables(db: CatalogStore, params: URLSearchParams) {
  const input = query.parse(Object.fromEntries(params));
  const pg = db.dialect === "postgres";
  const directory = await db.query<{ name: string }>([pg
    ? "SELECT table_name AS name FROM information_schema.tables WHERE table_schema=current_schema() AND table_type='BASE TABLE' ORDER BY table_name"
    : "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name"]);
  const tables = directory.map(row => row.name).filter(name => pg || !/^(sqlite_|_cf_)/i.test(name));
  const table = input.table ?? (tables.includes("wallpapers") ? "wallpapers" : tables[0]);
  if (!table || !tables.includes(table)) throw new ApiError(404, "未找到数据表");
  const from = identifier(table);
  const fields = await db.query<Column>(pg ? [
    `SELECT a.attname AS name, array_position(i.indkey, a.attnum) + 1 AS pk
     FROM pg_catalog.pg_attribute a
     JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
     JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
     LEFT JOIN pg_catalog.pg_index i ON i.indrelid=c.oid AND i.indisprimary
     WHERE n.nspname=current_schema() AND c.relname=? AND a.attnum>0 AND NOT a.attisdropped
     ORDER BY a.attnum`, table,
  ] : ["PRAGMA table_info(" + from + ")"]);
  if (!fields.length) throw new ApiError(404, "未找到数据表");
  const columns = fields.map(field => field.name);
  const keys = fields.filter(field => field.pk).sort((a, b) => a.pk! - b.pk!);
  const order = keys.map(key => identifier(key.name)).join(",") || (pg ? "ctid" : "rowid");
  const [{ total }] = await db.query<{ total: number | string }>(["SELECT COUNT(*) AS total FROM " + from]);
  const size = Number(input.size);
  const pages = Math.max(1, Math.ceil(Number(total) / size));
  const page = Math.min(input.page, pages);
  const rows = await db.query<Record<string, unknown>>([
    "SELECT " + columns.map(projection).join(",") + " FROM " + from + " ORDER BY " + order + " LIMIT ? OFFSET ?",
    size, (page - 1) * size,
  ]);
  return { tables, table, columns, rows, total: Number(total), page, pages, size };
}

/** 前端复用分页返回值，避免额外维护数据库表清单。 */
export type TablePage = Awaited<ReturnType<typeof browseTables>>;
