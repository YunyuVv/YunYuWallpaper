import { store } from "@/lib/database";
import { respond } from "@/lib/http";
import { authenticate, checkOrigin, login, sessionCookie } from "@/lib/session";

/** 登录和退出都要求同源，成功后才修改浏览器 Cookie。 */
async function changeSession(request: Request) {
  let token = "";
  const result = await respond(async () => {
    checkOrigin(request);
    if (request.method === "DELETE") await authenticate(request, store(), true);
    else token = await login(store(), (await request.json().catch(() => null))?.password);
    return { ok: true };
  });
  if (result.ok) result.headers.set("Set-Cookie", sessionCookie(token));
  return result;
}

export { changeSession as POST, changeSession as DELETE };
