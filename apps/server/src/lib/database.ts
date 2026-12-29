import type { D1Database, R2Bucket } from "@cloudflare/workers-types";
import { getCloudflareContext } from "@opennextjs/cloudflare";
import postgres from "postgres";
import { r2Client } from "./r2.ts";

/** 共用 SQL 仅使用问号参数，驱动层负责绑定值和事务。 */
export type Statement = [string, ...(string | number | null)[]];

/** 仅核对对象元数据，不将视频读入服务内存。 */
type ObjectInfo = { size: number; mime?: string; sha256?: string };

/** 图库只依赖查询、原子写入和对象核验三个操作。 */
export interface CatalogStore {
  readonly dialect: "sqlite" | "postgres";
  query<T>(statement: Statement): Promise<T[]>;
  batch(statements: Statement[]): Promise<void>;
  head(privateFile: boolean, key: string): Promise<ObjectInfo | null>;
}

/** Cloudflare 运行时使用原生 D1 和双桶绑定。 */
export function bindings() {
  return getCloudflareContext().env as CloudflareEnv & {
    DB: D1Database; ORIGINALS: R2Bucket; PUBLIC_MEDIA: R2Bucket;
  };
}

/** D1 batch 中任意一条语句失败时，整件作品一起回滚。 */
function cloudflareStore(): CatalogStore {
  const env = bindings();
  const prepare = ([sql, ...params]: Statement) => env.DB.prepare(sql).bind(...params);
  return {
    dialect: "sqlite",
    /** 返回查询行，绑定始终限于本次请求。 */
    async query<T>(statement: Statement) {
      return (await prepare(statement).all<T>()).results;
    },
    /** 一次提交作品及所有终端的资源。 */
    async batch(statements) {
      await env.DB.batch(statements.map(prepare));
    },
    /** 根据用途选择私有或公开桶。 */
    async head(privateFile, key) {
      const object = await (privateFile ? env.ORIGINALS : env.PUBLIC_MEDIA).head(key);
      return object && { size: object.size, mime: object.httpMetadata?.contentType, sha256: object.customMetadata?.sha256 };
    },
  };
}

let pool: ReturnType<typeof postgres> | undefined;

/** Docker 下复用连接池，按需访问 R2。 */
function postgresStore(url: string): CatalogStore {
  const db = pool ??= postgres(url, { max: 5, idle_timeout: 20, connect_timeout: 5 });
  /** 将固定查询模板的占位符转为 PostgreSQL 位置参数。 */
  function run(client: postgres.Sql | postgres.TransactionSql, [sql, ...params]: Statement) {
    let index = 0;
    // 元数据中的双引号标识符可能包含问号，只转换标识符以外的参数。
    return client.unsafe(sql.replace(/"(?:[^"]|"")*"|\?/g, token => token === "?" ? "$" + ++index : token), params);
  }
  return {
    dialect: "postgres",
    /** PostgreSQL 的 BIGINT 在响应序列化时统一处理。 */
    async query<T>(statement: Statement) {
      return Array.from(await run(db, statement)) as T[];
    },
    /** 连接由驱动在提交或回滚后归还。 */
    async batch(statements) {
      await db.begin(async tx => {
        for (const statement of statements) await run(tx, statement);
      });
    },
    /** S3 HEAD 只读取文件大小、类型和发布工具写入的摘要。 */
    async head(privateFile, key) {
      const response = await r2Client().request(privateFile, key, { method: "HEAD" });
      if (response.status === 404) return null;
      if (!response.ok) throw new Error("R2 元数据读取失败");
      const headers = response.headers;
      return {
        size: Number(headers.get("content-length")),
        mime: headers.get("content-type") ?? undefined,
        sha256: headers.get("x-amz-meta-sha256") ?? undefined,
      };
    },
  };
}

/** 启动和健康检查不连接存储，第一次图库请求才获取运行环境。 */
export function store() {
  return process.env.DATABASE_URL ? postgresStore(process.env.DATABASE_URL) : cloudflareStore();
}
