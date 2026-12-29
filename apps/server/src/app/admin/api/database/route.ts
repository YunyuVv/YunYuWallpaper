import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { authenticate } from "@/lib/session";
import { browseTables } from "@/lib/table-browser";

/** 先校验后台会话再读取表目录与当前页，不提供写操作或任意 SQL 入口。 */
export function GET(request: Request) {
  return respond(async () => {
    const db = store();
    await authenticate(request, db);
    return browseTables(db, new URL(request.url).searchParams);
  });
}
