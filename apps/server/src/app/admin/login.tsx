import { useState, type FormEvent } from "react";
import { ArrowRight, Eye, EyeOff, LockKeyhole } from "lucide-react";
import { message, request } from "./shared";

/** 同一组海面、岛屿和日光轮廓用于登录页与导航。 */
export function Brand() {
  return <div className="brand"><svg viewBox="0 0 42 38" aria-hidden="true">
    <circle cx="28" cy="9" r="5.5" fill="#eeaa59" />
    <path d="M2 24C9 22 12 7 19 10S27 24 39 22Q30 31 2 24Z" fill="#66bbcf" />
    <path d="M1 25Q10 30 22 23T41 23Q36 33 21 34Q8 34 1 25" fill="#155872" />
    <path d="M2 25Q11 30 22 23T40 22" fill="none" stroke="white" strokeWidth="2.5" />
  </svg>云屿壁纸</div>;
}

/** 登录后才请求私有图库，左侧表单与右侧静态作品相互独立。 */
export function Login({ enter }: { enter: () => void }) {
  const [error, setError] = useState("");
  const [show, setShow] = useState(false);
  const [busy, setBusy] = useState(false);
  /** 凭据只用于创建服务端会话。 */
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    try {
      await request("session", "POST", { password: new FormData(event.currentTarget).get("password") });
      enter();
    } catch (e) { setError(message(e)); setBusy(false); }
  }
  return <main className="admin login"><section><Brand />
    <form onSubmit={submit}>
      <h1>登录管理后台</h1>
      <label htmlFor="password">管理员密码</label>
      <div className="password"><LockKeyhole />
        <input id="password" name="password" placeholder="请输入密码" required type={show ? "text" : "password"} autoComplete="current-password" />
        <button type="button" className="icon" aria-label={show ? "隐藏密码" : "显示密码"} onClick={() => setShow(!show)}>{show ? <EyeOff /> : <Eye />}</button>
      </div>
      {error && <p role="alert">{error}</p>}
      <button className="primary" disabled={busy}>{busy ? "登录中…" : "登录"}<ArrowRight /></button>
    </form>
  </section><div className="landscape" role="img" aria-label="风过青丘" /></main>;
}
