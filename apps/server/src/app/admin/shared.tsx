import { useEffect, useRef, useState, type ReactNode } from "react";
import { X } from "lucide-react";

export const devices = { desktop: "桌面", phone: "手机", tablet: "平板" };
export const sources = { ai: "AI 生成", original: "原创", bing: "Bing", pexels: "Pexels", other: "其他" };
export const states = { published: "已发布", draft: "草稿", archived: "已下架" };
export const groups = { categories: "分类", tags: "标签", collections: "专题" };

/** 管理请求只发送同源 Cookie，凭据过期时清空页面内的管理数据。 */
export async function request(path: string, method = "GET", data?: unknown, blob?: Blob, signal?: AbortSignal) {
  const headers: Record<string, string> = { "X-Yunyu-Admin": "1" };
  if (blob) headers["X-Yunyu-File"] = JSON.stringify(data);
  else if (data) headers["Content-Type"] = "application/json";
  const response = await fetch("/admin/api/" + path, { method, headers, signal, body: blob ?? JSON.stringify(data), cache: "no-store" });
  const result = await response.json().catch(() => null);
  if (response.status === 401 && path !== "session") window.dispatchEvent(new Event("signed-out"));
  if (!response.ok || !result) throw new Error(result?.error ?? "请求失败，请重试", { cause: result?.code });
  return result;
}

/** 展示可操作的失败提示。 */
export function message(error: unknown) {
  return error instanceof Error ? error.message : "操作失败，请重试";
}

/** 使用原生对话框管理焦点、键盘退出和背景隔离。 */
export function Modal({ title, children, close, busy = false, wide = false }: {
  title: string; children: ReactNode; close: () => void; busy?: boolean; wide?: boolean;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current!;
    dialog.showModal();
    return () => dialog.close();
  }, []);
  return <dialog ref={ref} className={wide ? "wide" : ""} aria-label={title}
    onCancel={event => { event.preventDefault(); if (!busy) close(); }}>
    <header><h2>{title}</h2><button type="button" className="icon" disabled={busy} aria-label="关闭" onClick={close}><X /></button></header>
    {children}
  </dialog>;
}

/** 个人偏好仅保存在当前浏览器，服务密钥不向前端传递。 */
export function usePreference(key: string, fallback: string) {
  const [value, setValue] = useState(() => localStorage.getItem("yunyu." + key) || fallback);
  return [value, (next: string) => { localStorage.setItem("yunyu." + key, next); setValue(next); }] as const;
}

/** 统一枚举选项文案。 */
export function options(labels: Record<string, string>) {
  return Object.entries(labels).map(([value, label]) => <option key={value} value={value}>{label}</option>);
}
