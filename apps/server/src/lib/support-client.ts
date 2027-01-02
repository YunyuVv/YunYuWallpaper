import type { SupportVisibility } from "@/lib/customer-support";
import { configChanged } from "./config-values.ts";

/** 公开配置读取不携带任何登录信息。 */
async function read(path: string, signal: AbortSignal) {
  const response = await fetch(path, { cache: "no-store", credentials: "omit",
    signal: AbortSignal.any([signal, AbortSignal.timeout(8000)]) });
  if (!response.ok) throw new Error("无法读取在线客服设置");
  return response.json();
}

/** 原管理页的快捷开关同时显示两个平台。 */
export async function readSupport(signal: AbortSignal): Promise<SupportVisibility> {
  const result = await read("/api/v1/support", signal);
  if (typeof result?.web !== "boolean" || typeof result?.macos !== "boolean") {
    throw new Error("在线客服设置异常");
  }
  return result;
}

export const supportChanged = configChanged("customer_support");

/** 订阅网站开关，关闭时一并隐藏已加载的窗口和入口，销毁时取消所有监听。 */
export function watchWebSupport(setEnabled: (enabled: boolean) => void) {
  const host = window as Window & {
    contactWidget?: { hide(): void; show(): void };
    ContactWidgetOnReady?: () => void;
  };
  let pending: AbortController | undefined;
  let visible = false;
  // 关闭发生在 SDK 初始化期间时，在就绪回调中补上隐藏操作。
  host.ContactWidgetOnReady = () => { if (!visible) host.contactWidget?.hide?.(); };

  /** 切回标签页或管理员刚保存时重新核对开关，丢弃上一次慢请求。 */
  async function refresh() {
    if (document.hidden) return;
    pending?.abort();
    const controller = new AbortController();
    pending = controller;
    const config = await read("/api/v1/config?platform=web", controller.signal).catch(() => null);
    const enabled = config?.customer_support?.enabled;
    if (controller.signal.aborted || typeof enabled !== "boolean" || visible === enabled) return;
    visible = enabled;
    setEnabled(visible);
    if (visible) host.contactWidget?.show?.();
    else host.contactWidget?.hide?.();
  }
  void refresh();
  window.addEventListener(supportChanged, refresh);
  document.addEventListener("visibilitychange", refresh);
  return () => {
    pending?.abort();
    delete host.ContactWidgetOnReady;
    window.removeEventListener(supportChanged, refresh);
    document.removeEventListener("visibilitychange", refresh);
  };
}
