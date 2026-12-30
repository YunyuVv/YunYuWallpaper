"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useBrowse } from "./browse";
import { legacyPath, searchPath, wallpaperPath } from "./routes";
import { ArrowLeft, ChevronLeft, ChevronRight, Expand, Heart, Search, X } from "lucide-react";
import { distinct, read, snapshot, type Detail, type Home, type Page, type Work } from "./catalog";
import { origin } from "./source";
import { Stage } from "./stage";
import s from "./gallery.module.css";

// 保留原有同源收藏键。外部图库按规范化域名分开保存，避免同名作品和缩略图串用。
const storageKey = "yunyu.web.favorites.v1" + (origin ? ":" + origin : "");
const navigation = [["/", "发现"], ["/wallpapers", "壁纸库"], ["/collections", "专题"],
  ["/favorites", "我的收藏"], ["/download", "下载"]] as const;

/** 独立路由传入可直接展示的首屏数据，收藏只在本机读取。 */
type GalleryProps = {
  view: "home" | "detail" | "library" | "collections" | "collection" | "saved" | "download";
  detail?: Detail; picks?: Work[]; groups?: Home["categories"]; initial?: Page;
  category?: string; collection?: string; query?: string; title?: string; description?: string | null;
  children?: ReactNode;
};

/** 收藏仅保留本机公开摘要，忽略无效的旧数据。 */
function savedWorks(): Work[] {
  try {
    const data = JSON.parse(localStorage.getItem(storageKey) ?? "[]");
    return Array.isArray(data) ? data.filter(w => w && typeof w.id === "string" && /^[a-z0-9-]{1,80}$/.test(w.id)
      && typeof w.title === "string" && typeof w.thumbnail_url === "string" && typeof w.category_name === "string").map(snapshot) : [];
  } catch { return []; }
}

/** 站点共用导航和收藏操作，当前页面与内容始终由 Next.js 路由决定。 */
export default function Gallery({ view, detail, picks = [], groups, initial, category = "", collection = "",
  query: initialQuery = "", title, description, children }: GalleryProps) {
  const router = useRouter();
  const path = usePathname();
  const browse = useBrowse();
  const [favorites, setFavorites] = useState<Work[]>([]);
  const [query, setQuery] = useState(initialQuery);
  const [searchOpen, setSearchOpen] = useState(false);
  const [focus, setFocus] = useState(false);
  const [notice, setNotice] = useState("");
  const search = useRef<HTMLInputElement>(null);
  const [from, setFrom] = useState<typeof browse.current>(null);
  const stage = view === "home" || view === "detail";
  const id = detail?.id;
  const sequence = view === "home" ? picks : from?.page.items ?? [];
  const index = sequence.findIndex(item => item.id === id);
  const active = view === "home" ? "/" : view === "download" ? "/download" :
    view === "collections" || view === "collection" ? "/collections" : view === "saved" ? "/favorites" : "/wallpapers";
  const back = from?.href ?? "/wallpapers";

  useEffect(() => {
    /** 兼容旧版分享和书签，不再写入片段地址。 */
    function redirectLegacy() {
      const href = legacyPath(location.hash);
      if (href) router.replace(href);
    }
    /** 在标签页之间同步本机收藏。 */
    function syncSaved() { setFavorites(savedWorks()); }
    redirectLegacy();
    syncSaved();
    const previous = browse.current;
    if (view === "detail" && previous?.page.items.some(item => item.id === id)) {
      setFrom(previous);
      setFocus(previous.focus);
    }
    window.addEventListener("hashchange", redirectLegacy);
    window.addEventListener("storage", syncSaved);
    return () => {
      window.removeEventListener("hashchange", redirectLegacy);
      window.removeEventListener("storage", syncSaved);
    };
  }, [browse, view, id, router]);

  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(""), 2400);
    return () => window.clearTimeout(timer);
  }, [notice]);

  /** 翻页上下文只驻留在当前标签页，独立链接不携带来源。 */
  function remember(page: Page, label: string) {
    browse.current = { href: location.pathname + location.search, page, label, y: window.scrollY, focus: false };
  }

  /** 第一次从首页进入详情允许返回首页，后续翻图只替换当前作品。 */
  function step(delta: number) {
    if (index < 0 || sequence.length < 2 || !delta) return;
    const next = sequence[(index + delta + sequence.length) % sequence.length];
    if (view === "home") remember({ items: sequence, next_cursor: null }, "发现");
    if (browse.current) browse.current.focus = focus;
    if (view === "home") router.push(wallpaperPath(next.id));
    else router.replace(wallpaperPath(next.id));
  }

  /** 输入框可由按钮或斜杠键唤起，回车后提交搜索。 */
  function openSearch() {
    setSearchOpen(true);
    requestAnimationFrame(() => search.current?.focus());
  }

  /** 只有浏览器成功持久化后才更新收藏标记。 */
  function favorite(item: Work) {
    const exists = favorites.some(w => w.id === item.id);
    const next = exists ? favorites.filter(w => w.id !== item.id) : [snapshot(item), ...favorites];
    try {
      localStorage.setItem(storageKey, JSON.stringify(next));
      setFavorites(next);
      setNotice(exists ? "已取消收藏" : "已加入我的收藏");
    } catch { setNotice("浏览器无法保存收藏"); }
  }

  useEffect(() => {
    /** 输入和浏览分别处理快捷键，避免与中文输入法冲突。 */
    function keyboard(event: KeyboardEvent) {
      if (event.metaKey || event.ctrlKey || event.altKey || event.isComposing || event.defaultPrevented) return;
      if (event.key === "Escape") {
        if (focus) exitFocus();
        else if (searchOpen) { search.current?.blur(); setSearchOpen(false); }
        else if (view === "detail") router.replace(back);
        return;
      }
      if (event.target instanceof HTMLInputElement) return;
      if (event.key === "/" && !focus) { event.preventDefault(); openSearch(); }
      if (stage && event.key === "ArrowRight") step(1);
      if (stage && event.key === "ArrowLeft") step(-1);
    }
    window.addEventListener("keydown", keyboard);
    return () => window.removeEventListener("keydown", keyboard);
  });

  /** 离开纯净预览后，继续翻图仍保留导航。 */
  function exitFocus() {
    if (browse.current) browse.current.focus = false;
    setFocus(false);
  }

  /** 库内键入即时检索并同步地址。其他栏目回车后进入全库。 */
  function changeQuery(value: string) {
    setQuery(value);
    if (view === "library") history.replaceState(null, "", searchPath(path, value));
  }

  /** 返回同一栏目时 Next.js 可能复用组件，主动清掉本地即时检索状态。 */
  function resetQuery() {
    setQuery("");
    setSearchOpen(false);
  }

  const saved = new Set(favorites.map(w => w.id));
  return <main className={s.site + (stage ? " " + s.immersive : "")} data-detail={view === "detail" && !focus}>
    {!focus && <header className={s.header}>
      <Link href="/" className={s.logo} aria-label="云屿壁纸首页" prefetch={false}>
        <img src="/yunyu-128.png" alt="" width={42} height={42} />云屿壁纸
      </Link>
      <nav aria-label="主导航">{navigation.map(([url, label]) =>
        <Link key={url} href={url} prefetch={false} onNavigate={url === path ? resetQuery : undefined}
          aria-current={active === url ? "page" : undefined}>{label}</Link>)}</nav>
      <div className={s.tools}>
        <button className={s.mobileSearch} onClick={openSearch} aria-label="打开搜索"><Search /></button>
        <form className={s.search + (searchOpen ? " " + s.open : "")} role="search" onSubmit={event => {
          event.preventDefault(); search.current?.blur(); setSearchOpen(false);
          if (view !== "library" && view !== "saved") router.push(searchPath("/wallpapers", query));
        }}>
          <Search size={17} />
          <input ref={search} placeholder="搜索壁纸" aria-label="搜索壁纸" value={query} maxLength={80}
            onChange={event => changeQuery(event.target.value)} onFocus={() => setSearchOpen(true)} />
          {query || searchOpen ? <button type="button" onClick={() => { changeQuery(""); setSearchOpen(false); }}
            aria-label="清空搜索"><X size={16} /></button> : <kbd>/</kbd>}
        </form>
        {stage && id && <button className={s.expand} title="纯净预览" aria-label="纯净预览" onClick={() => setFocus(true)}><Expand size={21} /></button>}
      </div>
    </header>}
    {stage && <>
      {detail ? <Stage key={detail.id} detail={detail} home={view === "home"} liked={saved.has(detail.id)}
        toggle={favorite} notify={setNotice} focus={focus} close={exitFocus}
        remember={() => remember({ items: picks, next_cursor: null }, "发现")} /> :
        <div className={s.message} role="status">还没有上架的壁纸</div>}
      {!focus && view === "detail" && <Link href={back} replace prefetch={false} className={s.back}>
        <ArrowLeft size={17} />返回{from?.label ?? "壁纸库"}</Link>}
      {!focus && sequence.length > 1 && index >= 0 && <div className={s.reel} aria-label="切换壁纸">
        <button className={s.circle} aria-label="上一张" onClick={() => step(-1)}><ChevronLeft /></button>
        <div className={s.film}>{sequence.map((w, i) => Math.abs(i - index) <= 2 && <button key={w.id} aria-label={w.title}
          aria-current={i === index} onClick={() => step(i - index)}><img alt="" src={w.thumbnail_url} /></button>)}</div>
        <span className={s.count}>{index + 1} / {sequence.length}</span>
        <button className={s.circle} aria-label="下一张" onClick={() => step(1)}><ChevronRight /></button>
      </div>}
    </>}
    {children}
    {!stage && view !== "download" && <Library key={path + "?" + query.trim()} path={path}
      favorites={view === "saved" ? favorites : undefined} directory={view === "collections"}
      category={category} collection={collection} groups={groups} query={query.trim()}
      initial={query.trim() === initialQuery ? initial : undefined}
      title={title} description={description} saved={saved} toggle={favorite} remember={remember} reset={resetQuery} />}
    <div className={s.notice} role="status">{notice}</div>
  </main>;
}

/** 首屏由服务端提供，后续筛选和翻页才请求公开接口。 */
function Library({ path, favorites, directory, category, collection, groups, query, initial,
  title, description, saved, toggle, remember, reset }: {
  path: string; favorites?: Work[]; directory: boolean; category: string; collection: string;
  groups?: Home["categories"]; query: string; initial?: Page; title?: string; description?: string | null;
  saved: Set<string>; toggle: (work: Work) => void; remember: (page: Page, label: string) => void; reset: () => void;
}) {
  const browse = useBrowse();
  const [page, setPage] = useState(initial);
  const [cursor, setCursor] = useState("");
  const [retry, setRetry] = useState(0);
  const [busy, setBusy] = useState(!initial && !favorites && !directory);
  const [failure, setFailure] = useState(false);
  const [categories, setGroups] = useState(groups);
  const [groupError, setGroupError] = useState(false);
  const [moreGroups, setMoreGroups] = useState(false);
  const href = searchPath(path, query);
  const label = directory ? "专题" : favorites ? "我的收藏" : title || "壁纸库";

  useEffect(() => {
    const previous = browse.current;
    if (!previous || previous.href !== href) return;
    browse.current = null;
    if (!favorites) setPage(previous.page);
    const frame = requestAnimationFrame(() => window.scrollTo(0, previous.y));
    return () => cancelAnimationFrame(frame);
  }, [browse, href]);

  useEffect(() => {
    if (favorites || directory || (initial && !cursor)) return;
    const controller = new AbortController();
    setBusy(true); setFailure(false);
    const timer = setTimeout(async () => {
      try {
        const result = await read<Page>(collection ? "collections/" + collection : "wallpapers",
          { ...(query && { q: query }), ...(category && { category }), ...(cursor && { cursor }), limit: "12" }, controller.signal);
        if (!controller.signal.aborted) setPage(prev => cursor && prev ?
          { ...result, items: distinct([...prev.items, ...result.items]) } : result);
      } catch { if (!controller.signal.aborted) setFailure(true); }
      finally { if (!controller.signal.aborted) setBusy(false); }
    }, query && !cursor ? 260 : 0);
    return () => { clearTimeout(timer); controller.abort(); };
  }, [cursor, category, collection, query, initial, retry, favorites, directory]);

  /** 分类和专题目录分别沿各自的游标追加。 */
  async function loadGroups() {
    if (!categories?.next_cursor) return;
    setMoreGroups(true); setGroupError(false);
    try {
      const result = await read<Home["categories"]>(directory ? "collections" : "categories", { cursor: categories.next_cursor });
      setGroups({ ...result, items: [...categories.items, ...result.items] });
    } catch { setGroupError(true); }
    finally { setMoreGroups(false); }
  }

  const items = favorites?.filter(w => (w.title + w.category_name + w.id).toLowerCase().includes(query.toLowerCase())) ?? page?.items ?? [];
  const filters = categories?.items ?? [];
  const more = categories?.next_cursor && <button disabled={moreGroups} className={directory ? s.more : undefined}
    onClick={loadGroups}>{groupError ? "重试" : directory ? "更多专题" : "更多分类"}</button>;
  return <section className={s.library}>
    {collection && <Link className={s.parent} href="/collections" prefetch={false}><ArrowLeft size={16} />全部专题</Link>}
    <h1>{label}</h1>
    {description && <p className={s.intro}>{description}</p>}
    {!favorites && !collection && !directory && <div className={s.filters}>
      <Link aria-current={!category ? "page" : undefined} href={searchPath("/wallpapers", query)} prefetch={false}>全部</Link>
      {filters.map(c => <Link key={c.id} aria-current={category === c.id ? "page" : undefined}
        href={searchPath("/categories/" + c.id, query)} prefetch={false}>{c.name}</Link>)}
      {category && !filters.some(c => c.id === category) && <Link aria-current="page" href={href}>{label}</Link>}
      {more}
    </div>}
    {directory ? <>
      <div className={s.grid}>{filters.map(c => <Link className={s.cover} key={c.id}
        href={"/collections/" + c.id} prefetch={false}>
        <img src={c.cover_url} loading="lazy" alt="" />
        <strong>{c.name}</strong><span>{c.count} 张壁纸</span>
      </Link>)}</div>
      {more}
      {!filters.length && <div className={s.message}>暂无公开专题<Link href="/wallpapers">浏览壁纸库</Link></div>}
    </> : <>
      <div className={s.grid}>{items.map(item => <article key={item.id}>
        <Link className={s.tile} href={wallpaperPath(item.id)} prefetch={false}
          onNavigate={() => remember({ items, next_cursor: page?.next_cursor ?? null }, label)}>
          <img src={item.thumbnail_url} loading="lazy" alt="" />
          <strong>{item.title}</strong><span>{item.category_name}</span>
        </Link>
        <button className={s.like} aria-label={saved.has(item.id) ? "取消收藏" : "收藏"} aria-pressed={saved.has(item.id)}
          onClick={() => toggle(item)}><Heart size={18} /></button>
      </article>)}</div>
      {failure ? <div className={s.message}>无法载入壁纸<button onClick={() => setRetry(n => n + 1)}>重试</button></div> :
        busy ? <div className={s.message}>正在加载…</div> :
        !items.length ? <div className={s.message}>{favorites && !query ? "还没有收藏的壁纸" : "没有找到匹配的壁纸"}
          <Link href="/wallpapers" onNavigate={reset}>{favorites ? "浏览壁纸库" : "清除筛选"}</Link></div> :
        page?.next_cursor && <button className={s.more} onClick={() => setCursor(page.next_cursor!)}>加载更多</button>}
    </>}
  </section>;
}
