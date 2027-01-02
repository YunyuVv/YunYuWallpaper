import { useEffect, useState } from "react";
import type { SupportVisibility } from "@/lib/customer-support";
import { readSupport, supportChanged } from "@/lib/support-client";
import { message, request } from "./shared";

/** 单个平台的切换由服务端确认后再显示结果，避免把本机偏好当作全站设置。 */
export function SupportSettings() {
  const [settings, setSettings] = useState<SupportVisibility>();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [revision, retry] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    setError("");
    readSupport(controller.signal).then(setSettings).catch(e => {
      if (!controller.signal.aborted) setError(message(e));
    });
    return () => controller.abort();
  }, [revision]);

  /** 只更新本次操作的平台，失败后重新读取后台的实际值。 */
  async function save(platform: keyof SupportVisibility, enabled: boolean) {
    setSaving(true);
    try {
      const result: SupportVisibility = await request("support", "POST", { platform, enabled });
      setSettings(result);
      if (platform === "web") window.dispatchEvent(new Event(supportChanged));
    } catch (e) {
      setSettings(undefined);
      setError(message(e));
    } finally {
      setSaving(false);
    }
  }

  return <>
    <h2>在线客服</h2>
    {error ? <div role="alert">{error}<button className="text" onClick={() => retry(n => n + 1)}>重新读取</button></div>
      : !settings ? <div role="status">正在读取…</div>
      : (["macos", "web"] as const).map(platform =>
        <label key={platform}>{platform === "macos" ? "macOS 客户端" : "网站"}
          <input type="checkbox" role="switch" checked={settings[platform]} disabled={saving}
            onChange={event => save(platform, event.target.checked)} />
        </label>)}
  </>;
}
