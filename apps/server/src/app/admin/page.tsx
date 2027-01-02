"use client";

import { useEffect, useRef, useState } from "react";
import { ArrowRight, BookOpen, ChevronRight, Database, FolderClosed, Images, Layers,
  LogOut, Menu, Plus, RefreshCw, Settings, Tag, X } from "lucide-react";
import type { Group, Kind, Library, Work } from "@/lib/admin";
import { devices, groups, message, options, request, sources, states, usePreference } from "./shared";
import { Brand, Login } from "./login";
import { Editor, GroupEditor } from "./editor";
import { Catalog, Cards, emptyFilters, type Filters } from "./catalog";
import { BatchUpload } from "./batch-upload";
import { BatchManage } from "./batch-manage";
import { SupportSettings } from "./support-settings";
import "./admin.css";
import "./batch.css";

const sections = { works: "壁纸管理", overview: "图库概览", categories: "分类管理", tags: "标签管理",
  collections: "专题管理", settings: "系统设置" };
const icons = { categories: FolderClosed, tags: Tag, collections: Layers };
/** 当前管理分区。 */
type Section = keyof typeof sections;
/** 每次只打开一个编辑窗口。 */
type Active = { kind: "uploadMany"; files: File[] } | { kind: "manageMany"; library: Library } | { kind: "works"; work?: Work; addDevice?: boolean } | { kind: Kind; group?: Group };

/** 分组列表显示全库引用数，排序和显隐仅适用于分类与专题。 */
function Groups({ kind, entries, edit }: { kind: Kind; entries: Group[]; edit: (group?: Group) => void }) {
  const Icon = icons[kind];
  if (!entries.length) return <div className="panel empty"><Icon />暂无{groups[kind]}
    <button className="text" onClick={() => edit()}>新建{groups[kind]}<ArrowRight /></button></div>;
  return <div className="panel groups">
    <div className="groupRow labels"><span>{groups[kind]}名称</span><span>关联壁纸</span>
      {kind !== "tags" && <><span className="order">排序</span><span>可见性</span></>}<span>操作</span></div>
    {entries.map(group => <button key={group.id} className="groupRow" onClick={() => edit(group)}>
      <strong><Icon /><small>#{group.db_id}</small>{group.name}</strong><span>{group.used}</span>
      {kind !== "tags" && <><span className="order">{group.sort_order}</span>
        <span className={"badge " + (group.is_visible ? "published" : "archived")}>{group.is_visible ? "显示" : "隐藏"}</span></>}
      <span className="link">编辑</span>
    </button>)}
  </div>;
}

/** 上传默认值保存在本机，环境信息只读。 */
function Preferences({ library }: { library: Library }) {
  const [device, setDevice] = usePreference("target", "desktop");
  const [source, setSource] = usePreference("source", "ai");
  return <section className="panel settings">
    <h2>上传偏好</h2>
    <label>默认设备<select value={device} onChange={e => setDevice(e.target.value)}>{options(devices)}</select></label>
    <label>默认来源<select value={source} onChange={e => setSource(e.target.value)}>{options(sources)}</select></label>
    <SupportSettings />
    <h2>运行环境</h2>
    <div>数据库<span>{library.database}</span></div>
    <div>资源分发<span>{library.media.startsWith("/") ? "本地模拟桶" : library.media}</span></div>
    <div>开发者<a href="/admin/api-docs" target="_blank" rel="noopener">API 文档 ↗</a></div>
  </section>;
}

/** 管理页集中维护会话、请求、导航和弹窗，编辑后从服务端刷新同一组筛选结果。 */
export default function Admin() {
  const [section, setSection] = useState<Section>("works");
  const [library, setLibrary] = useState<Library>();
  const [signedOut, setSignedOut] = useState(false);
  const [active, setActive] = useState<Active>();
  const [uploads, countUpload] = useState(0);
  const [page, setPage] = useState(1);
  const [filters, setFilters] = useState(emptyFilters);
  const [search, setSearch] = useState("");
  const [revision, refresh] = useState(0);
  const [loading, setLoading] = useState(true);
  const [drawer, setDrawer] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const epoch = useRef(0);
  const kind = section === "categories" || section === "tags" || section === "collections" ? section : null;

  /** 切换筛选时回到第一页。 */
  function filter(patch: Partial<Filters>) {
    setFilters(current => ({ ...current, ...patch }));
    setPage(1);
  }
  /** 切换栏目清除上次搜索，概览可按状态跳回列表。 */
  function navigate(next: Section, status = "") {
    setSection(next); setDrawer(false); setSearch(""); filter({ ...emptyFilters, status });
  }
  /** 注销后清除私有资料并让在途请求失效。 */
  function reset() {
    epoch.current++;
    setLibrary(undefined); setActive(undefined); setSignedOut(true); navigate("works");
    setNotice(""); setError("");
  }
  useEffect(() => {
    window.addEventListener("signed-out", reset);
    return () => window.removeEventListener("signed-out", reset);
  }, []);
  const { status, q, category, type, target } = filters;
  useEffect(() => {
    if (signedOut) return;
    const current = ++epoch.current;
    const params = new URLSearchParams({ page: String(page) });
    for (const [key, value] of Object.entries({ status, q, category, type, target })) {
      if (value) params.set(key, value);
    }
    setError(""); setLoading(true);
    request("library?" + params).then((data: Library) => {
      if (current !== epoch.current) return;
      if (page > Math.max(1, data.pages)) setPage(Math.max(1, data.pages));
      else setLibrary(data);
    }).catch(e => { if (current === epoch.current) setError(message(e)); })
      .finally(() => { if (current === epoch.current) setLoading(false); });
    return () => { epoch.current++; };
  }, [signedOut, page, q, category, status, type, target, revision]);
  useEffect(() => {
    if (q === search.trim()) return;
    const timer = setTimeout(() => filter({ q: search.trim() }), 300);
    return () => clearTimeout(timer);
  }, [q, search]);
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(""), 2700);
    return () => clearTimeout(timer);
  }, [notice]);
  /** 主动注销时先使服务器会话失效。 */
  async function logout() {
    try { await request("session", "DELETE"); reset(); }
    catch (e) { setError(message(e)); }
  }
  /** 提交后保留当前页，新增作品回到无筛选的第一页。 */
  function done(text: string) {
    if (active?.kind === "uploadMany" || (active?.kind === "works" && !active.work)) {
      // 新增成功后让看图模式选中第一页的最新作品，编辑已有作品则保持当前位置。
      countUpload(n => n + 1);
      navigate("works");
    }
    setActive(undefined); setNotice(text); refresh(n => n + 1);
  }
  /** 管理入口依据当前分区打开对应表单。 */
  function create() {
    setActive(kind ? { kind } : { kind: "works" });
  }
  /** 打开批量队列，保留从单项表单多选的文件。 */
  function many(files: File[] = []) {
    setActive({ kind: "uploadMany", files });
  }
  /** 概览、表格与网格共用编辑器。 */
  function edit(work: Work, addDevice = false) {
    setActive({ kind: "works", work, addDevice });
  }
  /** 桌面和窄屏共用栏目与选中状态。 */
  function nav(key: Section, label = sections[key]) {
    return <button key={key} aria-current={section === key ? "page" : undefined}
      onClick={() => navigate(key)}>{label}</button>;
  }
  if (signedOut) return <Login enter={() => setSignedOut(false)} />;
  const retry = error && <div className="error" role="alert">{error}<button onClick={() => refresh(n => n + 1)}>重试</button></div>;
  if (!library) return <main className="admin waiting"><Brand />{retry || <span>正在加载…</span>}</main>;
  return <div className="admin shell" onKeyDown={e => { if (e.key === "Escape") setDrawer(false); }}>
    <div className="mast">
      <div className="bar">
        <button className="icon mobile" aria-expanded={drawer} aria-controls="sections"
          aria-label={drawer ? "收起菜单" : "打开菜单"} onClick={() => setDrawer(!drawer)}>{drawer ? <X /> : <Menu />}</button>
        <Brand />
        <nav id="sections" className={drawer ? "open" : ""} aria-label="管理菜单">
          {nav("works")}{nav("categories", "分类")}{nav("tags", "标签")}{nav("collections", "专题")}{nav("overview")}
          <a href="/admin/config">系统配置</a>
        </nav>
        <a className="dbLink" href="/admin/database" aria-label="数据库" title="数据库"><Database /><span>数据库</span></a>
        <a className="docsLink" href="/admin/api-docs" target="_blank" rel="noopener" aria-label="API 文档"><BookOpen /><span>API 文档</span></a>
        <button className="icon" title="系统设置" aria-label="系统设置" aria-current={section === "settings" ? "page" : undefined}
          onClick={() => navigate("settings")}><Settings /></button>
        <button className="icon" aria-label="退出登录" title="退出登录" onClick={logout}><LogOut /></button>
      </div>
    </div>
    <main>
      {retry}
      {section === "works" ? <Catalog key={uploads} {...{ library, filters, filter, search, setSearch, page, setPage,
        edit, done, loading, create }} uploadMany={() => many()} manageMany={() => setActive({ kind: "manageMany", library })} reload={() => refresh(n => n + 1)} clear={() => navigate("works")} /> :
        <header><h1>{sections[section]}</h1>
          <button className="icon" disabled={loading} title="刷新" aria-label="刷新" onClick={() => refresh(n => n + 1)}><RefreshCw /></button>
          {section !== "settings" && <button className="primary" onClick={create}><Plus />{kind ? "新建" + groups[kind] : "上传壁纸"}</button>}
        </header>}
      {section === "overview" && <>
        <div className="stats">{Object.entries({ total: "全部壁纸", ...states }).map(([key, label]) =>
          <button key={key} onClick={() => navigate("works", key === "total" ? "" : key)}>
            <span className={key}>{label}</span><b>{library.stats[key as keyof Library["stats"]]}</b><ChevronRight />
          </button>)}</div>
        <header><h2>最近更新</h2><button className="text" onClick={() => navigate("works")}>查看全部<ChevronRight /></button></header>
        {library.items.length ? <Cards items={library.items.slice(0, 8)} library={library} select={edit} /> :
          <div className="empty panel"><Images />暂无壁纸</div>}
      </>}
      {kind && <Groups kind={kind} entries={library[kind]} edit={group => setActive({ kind, group })} />}
      {section === "settings" && <Preferences library={library} />}
    </main>
    {active && (active.kind === "uploadMany" ? <BatchUpload initial={active.files} library={library} close={() => setActive(undefined)} done={done} /> :
      active.kind === "manageMany" ? <BatchManage library={active.library} close={() => setActive(undefined)} done={done} /> :
      active.kind === "works" ? <Editor many={many} library={library} work={active.work} addDevice={active.addDevice} close={() => setActive(undefined)} done={done} /> :
      <GroupEditor kind={active.kind} group={active.group}
        hasFeatured={library.collections.some(g => g.id === "featured")} close={() => setActive(undefined)} done={done} />)}
    {notice && <div role="status" className="toast">{notice}</div>}
  </div>;
}
