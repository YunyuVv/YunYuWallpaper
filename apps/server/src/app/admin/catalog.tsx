import { useEffect, useRef, useState } from "react";
import { ArrowRight, Check, ChevronLeft, ChevronRight, Columns2, Copy, ExternalLink, FileImage,
  HardDrive, Images, LayoutGrid, List, Maximize2, Monitor, Pencil, Play, Plus, RefreshCw,
  Scan, Search, SlidersHorizontal, Smartphone, Tablet, X } from "lucide-react";
import type { Library, Work } from "@/lib/admin";
import { missingTargets } from "./editor";
import { devices, message, Modal, options, request, sources, states, usePreference } from "./shared";

export const emptyFilters = { status: "", category: "", type: "", target: "", q: "" };
const modes = { studio: [Columns2, "看图模式"], grid: [LayoutGrid, "网格视图"], list: [List, "列表视图"] } as const;
const types = { image: "图片", video: "视频" };
const deviceIcons = { desktop: Monitor, phone: Smartphone, tablet: Tablet };
/** 和管理查询参数保持一一对应，空字符串表示不限制。 */
export type Filters = typeof emptyFilters;
/** 管理列表只接收当前页，筛选、提交与翻页由父组件统一处理。 */
type Props = {
  library: Library; filters: Filters; filter: (patch: Partial<Filters>) => void; clear: () => void;
  search: string; setSearch: (value: string) => void; page: number; setPage: (value: number) => void;
  uploadMany: () => void; manageMany: () => void; reload: () => void; loading: boolean; edit: (work: Work, addDevice?: boolean) => void; done: (text: string) => void; create: () => void;
};
/** 只把正式分发文件作为可选规格。 */
type Asset = Work["assets"][number];

/** 让缩略图与当前设备、类型匹配，切换筛选时不会错用另一端的封面。 */
function files(work: Work, filters: Filters) {
  return work.assets.filter(a => (a.role === "image" || a.role === "video") &&
    (!filters.type || a.role === filters.type) && (!filters.target || a.target === filters.target));
}

/** 预览优先选用中等尺寸的静态图，网格和列表只请求缩略图。 */
function poster(work: Work, file: Asset, large = false) {
  const role = file.role === "video" ? "video_cover" : "preview";
  const assets = work.assets.filter(a => a.target === file.target);
  return (large && assets.find(a => a.role === role)?.url) || assets.find(a => a.role === "thumbnail")?.url;
}

/** 分类隐藏会影响已发布作品在客户端的可见性。 */
function Badge({ work, library }: { work: Work; library: Library }) {
  const hidden = work.status === "published" && !library.categories.find(g => g.slug === work.category)?.is_visible;
  return <span className={"badge " + (hidden ? "archived" : work.status)}>{hidden ? "分类隐藏" : states[work.status]}</span>;
}

/** 网格优先展示封面，概览和图库分别指定点击行为。 */
export function Cards({ items, library, select, filters = emptyFilters }: {
  items: Work[]; library: Library; select: Props["edit"]; filters?: Filters;
}) {
  return <div className="cards">{items.map(work => {
    const matches = files(work, filters);
    const file = matches[0] ?? files(work, emptyFilters)[0];
    return <button className="card" key={work.id} onClick={() => select(work)}>
      <span className="cover"><img loading="lazy" src={poster(work, file)} alt="" />
        {matches.some(a => a.role === "video") && <Play fill="currentColor" />}</span>
      <span className="summary"><strong>{work.title}</strong><small>#{work.db_id} · {library.categories.find(g => g.slug === work.category)?.name}
        {" · "}{file.width} × {file.height}</small></span><Badge work={work} library={library} />
    </button>;
  })}</div>;
}

/** 仅采样当前静态预览的 48 × 32 小图。跨域图片不可读时保留数据库主色。 */
function palette(image: HTMLImageElement) {
  const canvas = document.createElement("canvas");
  canvas.width = 48;
  canvas.height = 32;
  const context = canvas.getContext("2d");
  if (!context) return [];
  try {
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    const { data } = context.getImageData(0, 0, canvas.width, canvas.height);
    const samples: { light: number; hex: string }[] = [];
    for (let i = 0; i < data.length; i += 4) {
      if (data[i + 3] < 128) continue;
      const [r, g, b] = data.subarray(i, i + 3);
      samples.push({ light: r * 3 + g * 6 + b, hex: "#" + (0x1000000 + r * 65536 + g * 256 + b).toString(16).slice(1).toUpperCase() });
    }
    if (!samples.length) return [];
    samples.sort((a, b) => a.light - b.light);
    // 从暗部到高光依次选取真实像素，避开极少量纯黑或纯白噪点。
    return [...new Set([.025, .18, .38, .61, .82, .97].map(q => samples[Math.floor(q * samples.length)].hex))];
  } catch { return []; }
}

/** 主预览和右侧资料对应同一个分发规格，播放器只在打开大图时挂载。 */
function Details({ work, variants, library, done, edit }: Pick<Props, "library" | "done" | "edit"> & {
  work: Work; variants: Asset[];
}) {
  const [index, setIndex] = useState(0);
  const [viewing, setViewing] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [copied, setCopied] = useState("");
  const [colors, setColors] = useState<string[]>([]);
  useEffect(() => {
    if (!copied) return;
    const timer = setTimeout(() => setCopied(""), 1800);
    return () => clearTimeout(timer);
  }, [copied]);
  const file = variants[index] ?? variants[0];
  const Device = deviceIcons[file.target];
  const video = file.role === "video";
  const published = work.status === "published";
  const action = published ? "下架" : "发布";
  const hidden = !library.categories.find(g => g.slug === work.category)?.is_visible;
  /** 上下架无需提交正在查看的旧版资料或重传文件。 */
  async function changeStatus() {
    if (!confirm("确认" + action + "「" + work.title + "」？")) return;
    setBusy(true); setError("");
    try {
      await request("library", "POST", { action: "changeStatus", id: work.id, status: published ? "archived" : "published" });
      done("已" + action);
    } catch (e) { setError(message(e)); }
    finally { setBusy(false); }
  }
  /** 复制颜色值或成品的绝对地址，失败时提供可操作的反馈。 */
  async function copy(color?: string) {
    try {
      await navigator.clipboard.writeText(color ?? new URL(file.url, window.location.href).href);
      setCopied(color ?? "link"); setError("");
    } catch { setError(color ? "无法复制，颜色值为 " + color : "无法复制，请打开文件后复制地址"); }
  }
  const group = library.categories.find(g => g.slug === work.category);
  const mainColor = work.dominant_color?.toUpperCase();
  const swatches = colors.length ? colors : mainColor ? [mainColor] : [];
  return <div className="studio">
    <button className="art" aria-label={video ? "播放视频" : "放大预览"} onClick={() => setViewing(true)}>
      <img key={file.url} src={poster(work, file, true)} alt={work.title} onLoad={e => setColors(palette(e.currentTarget))} />
      <span className="artLabel"><Device />{devices[file.target]} · {video ? "视频" : "图片"}</span>
      {video && <span className="play"><Play fill="currentColor" /></span>}
      <span className="expand"><Maximize2 /></span>
    </button>
    <section className="inspector">
      <div className="caption"><Badge work={work} library={library} />
        <button className="icon" aria-label="复制链接" title={copied === "link" ? "已复制" : "复制链接"} onClick={() => copy()}>
          {copied === "link" ? <Check /> : <Copy />}</button>
        <a className="icon" href={file.url} target="_blank" rel="noopener" aria-label="打开文件" title="打开文件"><ExternalLink /></a>
      </div>
      <h1>{work.title}</h1>
      <p className="byline">#{work.db_id} <span>·</span> {group?.name} <span>·</span> {sources[work.source_type]}</p>
      {missingTargets(work).length > 0 && <button className="text" disabled={busy} onClick={() => edit(work, true)}><Plus />添加设备版本</button>}
      {variants.length > 1 && <select aria-label="选择分发规格" value={index}
        onChange={e => { setIndex(+e.target.value); setCopied(""); setColors([]); }}>
        {variants.map((a, i) => <option key={i} value={i}>{devices[a.target]} · {a.role === "video" ? "视频" : "图片"} · {a.variant}</option>)}
      </select>}
      <dl>
        <div><dt><Scan />分辨率</dt><dd>{file.width} × {file.height}</dd></div>
        <div><dt><FileImage />文件格式</dt><dd>{file.mime_type.split("/")[1].toUpperCase()}</dd></div>
        <div><dt><HardDrive />文件大小</dt><dd>{(file.size_bytes / 1048576).toFixed(2)} MB</dd></div>
        {video && <div><dt><Play />时长与帧率</dt><dd>{(file.duration_ms! / 1000).toFixed(1)} 秒 · {file.frame_rate} fps</dd></div>}
      </dl>
      {(mainColor || swatches.length > 0) && <div className="palette">
        <div>画面配色
          {mainColor && <button onClick={() => copy(mainColor)} title="复制主色" aria-label={"复制主色 " + mainColor}>
            <i style={{ backgroundColor: mainColor }} />{mainColor}</button>}
        </div>
        <div className="swatches">{swatches.map(color =>
          <button key={color} aria-label={"复制色值 " + color} title={color} onClick={() => copy(color)} style={{ backgroundColor: color }} />)}
        </div>
      </div>}
      {error && <p role="alert">{error}</p>}
      {copied && <div role="status" className="toast">{copied === "link" ? "已复制链接" : "已复制 " + copied}</div>}
      <div className="actions">
        <button className="primary" disabled={busy} onClick={() => edit(work)}><Pencil />编辑壁纸</button>
        <button className="bordered" disabled={busy || (!published && hidden)}
          title={!published && hidden ? "请先显示分类" : undefined} onClick={changeStatus}>{action}</button>
      </div>
    </section>
    {viewing && <Modal title={work.title} close={() => setViewing(false)} wide>
      <div className="viewer">{video ? <video src={file.url} controls autoPlay muted playsInline /> :
        <img src={file.url} alt={work.title} />}</div>
    </Modal>}
  </div>;
}

/** 多件作品共用胶片栏。键盘和点击同步切换，保证选中的缩略图可见。 */
function Filmstrip({ items, filters, current, select }: {
  items: Work[]; filters: Filters; current: Work; select: (work: Work) => void;
}) {
  const index = items.indexOf(current);
  const film = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const strip = film.current;
    const button = strip?.querySelector<HTMLButtonElement>("[aria-current=true]");
    if (!strip || !button) return;
    // 窗口变窄或设备旋转后，当前作品也要留在可见的缩略图范围内。
    const observer = new ResizeObserver(() => {
      strip.scrollLeft = button.offsetLeft - (strip.clientWidth - button.offsetWidth) / 2;
    });
    observer.observe(strip);
    observer.observe(button);
    return () => observer.disconnect();
  }, [current]);
  useEffect(() => {
    /** 对话框、表单和菜单保留原本的方向键行为。 */
    function move(event: KeyboardEvent) {
      if (event.metaKey || event.ctrlKey || event.altKey || document.querySelector("dialog[open]") ||
          (event.target instanceof Element && event.target.closest("input,textarea,select,nav"))) return;
      if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
      const next = items[index + (event.key === "ArrowLeft" ? -1 : 1)];
      if (next) select(next);
    }
    window.addEventListener("keydown", move);
    return () => window.removeEventListener("keydown", move);
  }, [items, index, select]);
  return <div className="filmbar">
    <div className="film" ref={film} aria-label="当前页壁纸">{items.map(work => {
      const file = files(work, filters)[0] ?? files(work, emptyFilters)[0];
      return <button key={work.id} title={work.title} aria-current={work === current} onClick={() => select(work)}>
        <img loading="lazy" src={poster(work, file)} alt={work.title} />
        {file.role === "video" && <Play fill="currentColor" />}
      </button>;
    })}</div>
    <div className="stepper">
      <button className="icon" aria-label="上一张" disabled={!index} onClick={() => select(items[index - 1])}><ChevronLeft /></button>
      {index + 1} / {items.length}
      <button className="icon" aria-label="下一张" disabled={index === items.length - 1} onClick={() => select(items[index + 1])}><ChevronRight /></button>
    </div>
  </div>;
}

/** 列表便于集中比对更新时间与不同设备的成品规格，点击名称回到看图模式。 */
function Rows({ library, filters, edit, select }: Pick<Props, "library" | "filters" | "edit"> & { select: Props["edit"] }) {
  return <div className="rows"><table><thead><tr>
    <th>壁纸名称</th><th className="device">设备</th><th className="medium">类型</th>
    <th>状态</th><th className="updated">更新时间</th><th>操作</th>
  </tr></thead>
    <tbody>{library.items.map(work => {
      const matches = files(work, filters);
      const variants = matches.length ? matches : files(work, emptyFilters);
      const file = variants[0];
      const Device = deviceIcons[file.target];
      const stamp = new Date(work.updated_at_ms);
      const both = variants.some(a => a.role !== file.role);
      const multi = variants.some(a => a.target !== file.target);
      return <tr key={work.id} onClick={() => select(work)}>
        <td><button className="pick"><img loading="lazy" src={poster(work, file)} alt="" />
          <span className="summary"><strong>{work.title}</strong><small>#{work.db_id} · {library.categories.find(g => g.slug === work.category)?.name}</small></span>
        </button></td>
        <td className="device"><span><Device />{multi ? "多端" : devices[file.target]}</span></td>
        <td className="medium">{both ? "图片 / 视频" : file.role === "video" ? "视频" : "图片"}</td>
        <td><Badge work={work} library={library} /></td>
        <td className="updated"><time dateTime={stamp.toISOString()}>{stamp.toLocaleString("sv-SE").slice(0, 16)}</time></td>
        <td><button className="text" onClick={e => { e.stopPropagation(); edit(work); }}>编辑</button></td>
      </tr>;
    })}</tbody>
  </table></div>;
}

/** 统一三种查看方式的搜索、筛选和位置，视图切换保留当前选择。 */
export function Catalog({ library, filters, filter, search, setSearch, clear, page, setPage, edit, done, loading, create, reload, uploadMany, manageMany }: Props) {
  const [mode, setMode] = usePreference("view", "studio");
  const [expanded, expand] = useState(false);
  const [selected, setSelected] = useState("");
  const current = library.items.find(item => item.id === selected) ?? library.items[0];
  const matches = current && files(current, filters);
  const count = [filters.category, filters.type, filters.target].filter(Boolean).length;
  /** 从网格或表格定位作品时同时打开看图模式。 */
  function inspect(work: Work) {
    setSelected(work.id);
    if (mode !== "studio") setMode("studio");
  }
  return <section className="catalog" aria-busy={loading} aria-label="壁纸管理">
    <div className="toolbar">
      <div className="tabs">{Object.entries({ "": "全部", ...states }).map(([key, label]) =>
        <button key={key} aria-pressed={key === filters.status} onClick={() => filter({ status: key })}>
          {label}<span>{library.stats[(key || "total") as keyof Library["stats"]]}</span></button>)}</div>
      <div className="tools">
        <label className="search"><Search /><input type="search" aria-label="搜索壁纸" maxLength={160} placeholder="标题或 #编号" value={search} onChange={e => setSearch(e.target.value)} /></label>
        <button className="filterButton" aria-label="筛选" aria-expanded={expanded} aria-controls="filters" onClick={() => expand(!expanded)}>
          <SlidersHorizontal /><span>筛选</span>{count || null}</button>
        <div className="modes">
          {Object.entries(modes).map(([key, [Icon, label]]) => <button className="icon" key={key} title={label}
            aria-label={label} aria-pressed={mode === key} onClick={() => setMode(key)}><Icon /></button>)}
        </div>
        <div className="batchTriggers">
          <button className="text" disabled={loading || !current || search.trim() !== filters.q} onClick={manageMany}>批量管理</button>
          <button className="bordered" onClick={uploadMany}>批量上传</button>
          <button className="primary" onClick={create}><Plus />上传壁纸</button>
        </div>
      </div>
    </div>
    <div className="filters" id="filters" hidden={!expanded}>
      <select aria-label="筛选分类" value={filters.category} onChange={e => filter({ category: e.target.value })}>
        <option value="">全部分类</option>{library.categories.map(g => <option key={g.id} value={g.slug}>{g.name}</option>)}
      </select>
      <select aria-label="筛选类型" value={filters.type} onChange={e => filter({ type: e.target.value })}>
        <option value="">全部类型</option>{options(types)}</select>
      <select aria-label="筛选设备" value={filters.target} onChange={e => filter({ target: e.target.value })}>
        <option value="">全部设备</option>{options(devices)}</select>
      <button className="text" onClick={clear} disabled={!search && !Object.values(filters).some(Boolean)}>重置</button>
      <button className="icon" onClick={() => expand(false)} aria-label="收起筛选"><X /></button>
    </div>
    {!current ? <div className="empty"><Images />{loading ? "正在加载…" : library.stats.total ? "没有匹配的壁纸" : "还没有壁纸"}
      {!loading && <button className="text" onClick={library.stats.total ? clear : create}>
        {library.stats.total ? "清空筛选" : "上传第一张壁纸"}<ArrowRight /></button>}</div> :
      mode === "grid" ? <Cards items={library.items} library={library} filters={filters} select={inspect} /> :
      mode === "list" ? <Rows {...{ library, filters, edit }} select={inspect} /> : <>
        <Details key={[current.id, filters.target, filters.type].join(":")} work={current}
          variants={matches.length ? matches : files(current, emptyFilters)} {...{ library, done, edit }} />
        {library.items.length > 1 && <Filmstrip items={library.items} filters={filters} current={current} select={inspect} />}
      </>}
    <div className="pages">
      <button className="icon" aria-label="刷新" title="刷新" onClick={reload} disabled={loading}><RefreshCw /></button>
      共 {library.matched} 件
      {mode === "studio" && current && <time dateTime={new Date(current.updated_at_ms).toISOString()}>
        更新于 {new Date(current.updated_at_ms).toLocaleString("sv-SE").slice(0, 16)}</time>}
      {library.pages > 1 && <div className="stepper">
        <button className="icon" disabled={page <= 1 || loading} aria-label="上一页" onClick={() => setPage(page - 1)}><ChevronLeft /></button>
        {page} / {library.pages}
        <button className="icon" disabled={page >= library.pages || loading} aria-label="下一页" onClick={() => setPage(page + 1)}><ChevronRight /></button>
      </div>}
    </div>
  </section>;
}
