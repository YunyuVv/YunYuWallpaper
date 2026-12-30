"use client";

import { useEffect, useRef, useState } from "react";
import { Check, ChevronDown, Clock3, Download, Heart, Link2, LoaderCircle, Monitor, X } from "lucide-react";
import Link from "next/link";
import { wallpaperPath } from "./routes";
import { download, size, type Asset, type Detail, type Work } from "./catalog";
import { DevicePreview } from "./device-preview";
import s from "./gallery.module.css";

/** 以本机时间预览桌面，只有打开时钟时才启动计时器。 */
function Clock() {
  const [time, setTime] = useState(() => new Date());
  useEffect(() => {
    const timer = setInterval(() => setTime(new Date()), 10000);
    return () => clearInterval(timer);
  }, []);
  return <div className={s.clock}>
    <span>{time.toLocaleDateString("zh-CN", { month: "long", day: "numeric", weekday: "long" })}</span>
    {time.toLocaleTimeString("zh-CN", { hour: "2-digit", minute: "2-digit", hour12: false })}
  </div>;
}

/** 首页铺满画面，详情在模拟屏幕内裁切，同一作品只使用公开预览文件。 */
export function Stage({ detail, home, liked, toggle, notify, focus, close, remember }: {
  detail: Detail; home: boolean; remember: () => void; liked: boolean; toggle: (item: Work) => void;
  notify: (message: string) => void; focus: boolean; close: () => void;
}) {
  const { id } = detail;
  const [showClock, setShowClock] = useState(false);
  const [previewFailed, setPreviewFailed] = useState(false);
  const [ready, setReady] = useState(false);
  const [selected, setSelected] = useState("");
  const [busy, setBusy] = useState(false);
  const menu = useRef<HTMLDetailsElement>(null);
  const image = useRef<HTMLImageElement>(null);
  const assets = detail.assets;
  const preview = assets.find(a => a.role === "preview" || a.role === "video_cover");
  const versions = assets.filter(a => a.role === "image" || a.role === "video")
    .sort((a, b) => b.width * b.height - a.width * a.height);
  const current = versions.find(a => a.sha256 === selected) ?? versions[0];
  const src = preview && !previewFailed ? preview.url : detail.thumbnail_url;

  useEffect(() => {
    const element = image.current;
    if (!element) return;
    /** 直达详情时图片可能早于 React 加载完成，缓存命中和后续事件共用同一判断。 */
    function resolveImage() {
      if (element!.naturalWidth) setReady(true);
      else if (preview && !previewFailed) { setReady(false); setPreviewFailed(true); }
      else notify("当前图片无法显示");
    }
    if (element.complete) { resolveImage(); return; }
    element.addEventListener("load", resolveImage);
    element.addEventListener("error", resolveImage);
    return () => {
      element.removeEventListener("load", resolveImage);
      element.removeEventListener("error", resolveImage);
    };
  }, [src, focus, preview, previewFailed, notify]);

  useEffect(() => {
    /** 点选菜单外区域时收起规格列表。 */
    function outside(event: PointerEvent) {
      if (menu.current && !menu.current.contains(event.target as Node)) menu.current.open = false;
    }
    /** 退出规格列表优先于退出作品预览。 */
    function escape(event: KeyboardEvent) {
      if (event.key === "Escape" && menu.current?.open) {
        event.preventDefault(); menu.current.open = false; menu.current.querySelector("summary")?.focus();
      }
    }
    document.addEventListener("pointerdown", outside);
    document.addEventListener("keydown", escape);
    return () => { document.removeEventListener("pointerdown", outside); document.removeEventListener("keydown", escape); };
  }, []);

  /** 分享稳定的作品地址，不复制签名或临时文件地址。 */
  async function share() {
    const link = new URL(wallpaperPath(id), location.origin).href;
    try { await navigator.clipboard.writeText(link); notify("已复制壁纸链接"); }
    catch { window.prompt("复制壁纸链接", link); }
  }

  /** 下载按钮只提交当前选中的版本，失败时可以再次尝试。 */
  async function save(asset: Asset) {
    if (busy) return;
    setBusy(true);
    try { await download(id, asset); }
    catch (error) { notify(error instanceof Error ? error.message : "下载失败，请重试"); }
    finally { setBusy(false); }
  }

  const picture = src && <img key={src} ref={image} className={s.picture} src={src} alt={detail.title} fetchPriority="high" />;

  return <section className={s.stage} data-focus={focus} aria-label="壁纸预览" style={{ backgroundColor: detail.dominant_color ?? undefined }}>
    {(!home || !ready || focus) && <img className={s.base} src={detail.thumbnail_url} alt="" />}
    {(home || focus) && picture}
    {!focus && <div className={s.shade} />}
    {!home && <DevicePreview src={src} ready={ready} hidden={focus}>
      {!ready && <img src={detail.thumbnail_url} alt="" />}
      {!focus && picture}
    </DevicePreview>}
    {focus ? <>
      {showClock && <Clock />}
      <div className={s.hideTools}>
        <button className={s.circle} aria-label="桌面时钟" aria-pressed={showClock} title="桌面时钟" onClick={() => setShowClock(c => !c)}><Clock3 /></button>
        <button className={s.circle} aria-label="退出预览" title="退出预览" onClick={close}><X /></button>
      </div>
    </> : <>
      <div className={s.caption} aria-live="polite">
        <Link className={s.category} href={"/categories/" + detail.category} prefetch={false}>{detail.category_name}</Link>
        <h1>{home ? <Link href={wallpaperPath(id)} prefetch={false} onNavigate={remember}>{detail.title}</Link> : detail.title}</h1>
        <div className={s.meta}>
          {current && <>
            <Monitor size={16} /><span>{current.width} × {current.height}</span>
            <i /><span>{current.mime_type.split("/")[1].toUpperCase()}</span>
            <i /><span>{size(current.size_bytes)}</span>
          </>}
        </div>
        <div className={s.actions}>
          <div className={s.download}>
            <button disabled={!current || busy} onClick={() => current && save(current)}>
              {busy ? <LoaderCircle className={s.spinner} size={18} /> : <Download size={18} />}
              下载壁纸
            </button>
            {versions.length > 1 && <details ref={menu}>
              <summary aria-label="选择分辨率" title="选择分辨率"><ChevronDown size={17} /></summary>
              <div className={s.options}>
                {versions.map(a => <button key={a.role + a.variant} aria-pressed={current === a} onClick={() => {
                  setSelected(a.sha256);
                  if (menu.current) { menu.current.open = false; menu.current.querySelector("summary")?.focus(); }
                }}>
                  <Check size={15} />{a.width} × {a.height}<small>{a.mime_type.split("/")[1].toUpperCase()} · {size(a.size_bytes)}</small>
                </button>)}
              </div>
            </details>}
          </div>
          <button className={s.circle} title={liked ? "取消收藏" : "收藏壁纸"} aria-label={liked ? "取消收藏" : "收藏壁纸"}
            aria-pressed={liked} onClick={() => toggle(detail)}><Heart size={21} fill={liked ? "currentColor" : "none"} /></button>
          <button className={s.circle} title="复制壁纸链接" aria-label="复制壁纸链接" onClick={share}><Link2 size={21} /></button>
        </div>
      </div>
    </>}
  </section>;
}
