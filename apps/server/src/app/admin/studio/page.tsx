import { headers } from "next/headers";
import { authenticate } from "@/lib/session";
import { store } from "@/lib/database";
import { ApiError } from "@/lib/catalog";
import { Studio, StudioLogin } from "./studio";
import { styles, type Recipe } from "./model";
import "../admin.css";
import "../batch.css";

export const metadata = { title: "创作工坊 · 云屿壁纸" };

/** 直达地址也先校验后台会话，不向未登录访客渲染工坊。 */
export default async function StudioPage({ searchParams }: { searchParams: Promise<{ style?: string | string[] }> }) {
  const incoming = await headers();
  try {
    await authenticate({ headers: incoming }, store());
  } catch (error) {
    if (error instanceof ApiError && (error.status === 401 || error.status === 503)) return <StudioLogin />;
    throw error;
  }
  const { style } = await searchParams;
  const kind = typeof style === "string" && Object.hasOwn(styles, style) ? style as Recipe["kind"] : "frost";
  return <Studio key={kind} initialKind={kind} />;
}
