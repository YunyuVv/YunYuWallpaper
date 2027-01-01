"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { ArrowLeft, Check, ChevronLeft, ChevronRight, ChevronsUpDown, Download, FileDown, FileUp,
  Images, LayoutGrid, Maximize2, RotateCcw, Shuffle, SlidersHorizontal, X } from "lucide-react";
import type { Library } from "@/lib/admin";
import { BatchUpload } from "../batch-upload";
import { Login } from "../login";
import { message, request } from "../shared";
import { paint } from "./engine";
import { compositionIndex, frames, dimensions, drapes, frostPalettes, layouts, palettes, preset, readRecipe, silkPalettes,
  styles, variation, type Recipe } from "./model";
import { review, samplePreview, type Sample } from "./curation";
import { download, downloadImage, renderFile, title } from "./output";
import css from "./studio.module.css";

const templates = (Object.keys(styles) as Recipe["kind"][]).map(preset);

/** 登录后重新经过服务端校验，避免在客户端自行判定登录状态。 */
export function StudioLogin() {
  return <Login enter={() => location.reload()} />;
}

/** 仅底片上报一次绘制结果，主图、风格缩略图和文件导出不参与选片。 */
type Report = (recipe: Recipe, canvas: HTMLCanvasElement | null) => void;

/** 一整批按原序号统一比较。切换编辑或选片视图复用结果，换批时隔离迟到的旧任务。 */
function useReview(candidates: Recipe[]) {
  const [result, setResult] = useState<{ batch: Recipe[]; reasons: string[] }>();
  const report = useMemo<Report | undefined>(() => {
    if (!["silk", "frost"].includes(candidates[0].kind)) return;
    const samples = new Map<Recipe, Sample | null>();
    return (recipe, canvas) => {
      if (samples.has(recipe)) return;
      // 读取采样失败不应影响正常预览、手选或下载。
      try { samples.set(recipe, canvas ? samplePreview(canvas) : null); }
      catch { samples.set(recipe, null); }
      if (samples.size === candidates.length) {
        const reasons = review(candidates.map(item => samples.get(item) ?? null), candidates.map(compositionIndex));
        setResult({ batch: candidates, reasons });
      }
    };
  }, [candidates]);
  return { report, reasons: result?.batch === candidates ? result.reasons : undefined };
}

/** 预览优先显示，缩略图分帧绘制，切换参数时取消上一轮未执行的任务。 */
function Artwork({ recipe, edge, delay = 0, report }: {
  recipe: Recipe; edge: number; delay?: number; report?: Report;
}) {
  const ref = useRef<HTMLCanvasElement>(null);
  const [failure, setFailure] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    const canvas = ref.current!;
    // 先画到独立画布，避免调节参数时看到未画完的色块或上一轮的半幅画面。
    const timer = setTimeout(async () => {
      const buffer = document.createElement("canvas");
      try {
        await paint(buffer, recipe, edge, controller.signal);
        if (controller.signal.aborted) return;
        canvas.width = buffer.width;
        canvas.height = buffer.height;
        const ctx = canvas.getContext("2d");
        if (!ctx) throw new Error("画布不可用");
        ctx.drawImage(buffer, 0, 0);
        setFailure("");
        report?.(recipe, buffer);
      } catch (error) {
        if (!controller.signal.aborted) {
          setFailure(error instanceof Error ? error.message : "预览失败");
          report?.(recipe, null);
        }
      }
      finally { buffer.width = 0; }
    }, delay);
    return () => {
      clearTimeout(timer);
      controller.abort();
      // 换批时清空等待重绘的底片，主图保留到新画面完整生成。
      if (delay) canvas.width = 0;
    };
  }, [recipe, edge, delay, report]);
  return <><canvas ref={ref} aria-hidden="true" hidden={!!failure} />
    {failure && (edge >= 1600 ? <small role="alert">{failure}</small> : <small title={failure}>—</small>)}</>;
}

/** 大图和普通预览共享序号、勾选与键盘导航。 */
function Viewer({ current, index, count, selected, toggle, step }: {
  current: Recipe; index: number; count: number; selected: boolean; toggle: () => void; step: (delta: number) => void;
}) {
  const zoom = useRef<HTMLDialogElement>(null);
  const [expanded, setExpanded] = useState(false);
  const arrows = <div className={css.arrows}>
    <button aria-label="上一张" onClick={() => step(-1)}><ChevronLeft /></button>
    <span>{String(index + 1).padStart(2, "0")} <i>/</i> {count}</span>
    <button aria-label="下一张" onClick={() => step(1)}><ChevronRight /></button>
  </div>;
  const choice = <button className={css.take} aria-pressed={selected} onClick={toggle}>
    <Check />{selected ? "已选中" : "选中此图"}</button>;
  return <section className={css.viewer} aria-label="作品预览" onKeyDown={e => {
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      step(e.key === "ArrowLeft" ? -1 : 1);
    }
  }}>
    <button className={css.picture} aria-label="放大预览" onClick={() => { setExpanded(true); zoom.current?.showModal(); }}>
      <Artwork recipe={current} edge={1600} /><span><Maximize2 /></span>
    </button>
    <div className={css.transport}>
      <div><strong>{styles[current.kind].name}</strong><small>#{current.seed}</small></div>
      {arrows}{choice}
    </div>
    <dialog ref={zoom} className={css.zoom} aria-label="大图预览" onClose={() => setExpanded(false)}>
      {expanded && <Artwork recipe={current} edge={2560} />}
      <div className={css.transport}><button aria-label="关闭预览" onClick={() => zoom.current?.close()}><X /></button>
        {arrows}{choice}</div>
    </dialog>
  </section>;
}

/** 把风格入口收进带真实缩略图的选择器，浏览候选时保留整块画布。 */
function Generator({ base, current, change }: { base: Recipe; current: Recipe; change: (value: Partial<Recipe>) => void }) {
  const picker = useRef<HTMLDetailsElement>(null);
  // 仅在打开选择器时绘制风格缩略图，普通编辑不提前加载 Three.js。
  const [open, setOpen] = useState(false);
  const template = templates.find(item => item.kind === base.kind)!;
  return <details ref={picker} className={css.picker} onToggle={e => setOpen(e.currentTarget.open)} onKeyDown={e => {
    if (e.key === "Escape" && picker.current) picker.current.open = false;
  }} onBlur={e => {
    if (!e.currentTarget.contains(e.relatedTarget)) e.currentTarget.open = false;
  }}>
    <summary><Artwork recipe={base.kind === "frost" || base.kind === "silk" ? current : template} edge={144} />{styles[base.kind].name}<ChevronsUpDown /></summary>
    {open && <div>{templates.map(item => <button key={item.kind} aria-pressed={base.kind === item.kind}
      onMouseDown={e => e.preventDefault()} onClick={() => {
        picker.current!.open = false;
        if (base.kind !== item.kind) change({ ...item, frame: base.frame, seed: base.seed });
      }}>
      <Artwork recipe={item} edge={144} />{styles[item.kind].name}
      {base.kind === item.kind && <Check />}
    </button>)}</div>}
  </details>;
}

/** 数值和滑块使用同一范围，光源角度按整圈显示。 */
function Slider({ label, value, update, angle = false }: {
  label: string; value: number; update: (value: number) => void; angle?: boolean;
}) {
  const max = angle ? 359 : 100;
  return <label className={css.slider}>{label}
    <input type="range" min="0" max={max} value={value} aria-label={label}
      style={{ "--value": value / max * 100 + "%" } as React.CSSProperties}
      onChange={e => update(e.target.valueAsNumber)} />
    <output>{value}{angle && "°"}</output>
  </label>;
}

/** 玻璃构图和绸面垂坠使用相同的单选控件，各自只接受本材质支持的值。 */
function Composition<T extends string>({ options, value, update }: {
  options: Record<T, string>; value: T; update: (value: T) => void;
}) {
  return <div className={css.layouts}>
    <b>构图</b>
    <div className={css.tabs} role="group" aria-label="构图">
      {(Object.keys(options) as T[]).map(key => <button key={key} aria-pressed={value === key}
        onClick={() => update(key)}>{options[key]}</button>)}
    </div>
  </div>;
}

/** 玻璃和丝绸按材质区分色槽，其他生成器保留原配色和调节方式。 */
function Tuning({ base, change }: { base: Recipe; change: (value: Partial<Recipe>) => void }) {
  const frost = base.kind === "frost" ? base.frost : undefined;
  const silk = base.kind === "silk" ? base.silk : undefined;
  const swatches = silk ? silkPalettes : frost ? frostPalettes : palettes;
  const slots = silk ? ["暗褶", "底染", "反光", "丝光"]
    : frost ? ["暗部", "背光", "玻璃颜色", "透射光"] : ["底色", "中间色", "亮部", "光源"];
  const match = Object.entries(swatches).find(([, values]) => values.join() === base.colors.join());
  return <div className={css.group}>
    {frost && <Composition options={layouts} value={frost.layout} update={layout => change({ version: 2, frost: { ...frost, layout } })} />}
    {silk && <Composition options={drapes} value={silk.drape} update={drape => change({ version: 2, silk: { ...silk, drape } })} />}
    <div className={css.line}><b>配色</b><small>{match?.[0] ?? "自定义"}</small></div>
    <div className={css.swatches}>
      {Object.entries(swatches).map(([name, colors]) => <button key={name} title={name}
        aria-label={name} aria-pressed={match?.[0] === name} onClick={() => change({ colors: [...colors] })}
        style={{ background: "linear-gradient(125deg," + (frost ? [colors[0], colors[2], colors[1]] : colors).join(",") + ")" }} />)}
    </div>
    <div className={css.colors}>
      {base.colors.map((color, i) => <input key={i} type="color" value={color} title={slots[i] + " " + color}
        aria-label={slots[i]} onChange={e =>
          change({ colors: base.colors.map((value, n) => i === n ? e.target.value : value) })} />)}
    </div>
    {(["first", "second"] as const).map(field => <Slider key={field} label={styles[base.kind][field]}
      value={base[field]} update={value => change({ [field]: value })} />)}
    {frost && <>
      <Slider label="光源方向" value={frost.light} angle update={light => change({ frost: { ...frost, light } })} />
      <Slider label="水平位置" value={frost.position} update={position => change({ frost: { ...frost, position } })} />
    </>}
    {silk && <>
      <Slider label="光源方向" value={silk.light} angle update={light => change({ silk: { ...silk, light } })} />
      <Slider label="绸面旋转" value={silk.rotation} angle update={rotation => change({ silk: { ...silk, rotation } })} />
    </>}
  </div>;
}

/** 参数与选片只在本页持有，只有管理员主动打开上传队列时才请求图库和查重。 */
export function Studio({ initialKind = "frost" }: { initialKind?: Recipe["kind"] }) {
  const [base, setBase] = useState(() => preset(initialKind));
  const [count, setCount] = useState(20);
  const [index, setIndex] = useState(0);
  const [chosen, setChosen] = useState<number[]>([]);
  const [edge, setEdge] = useState(3840);
  const [format, setFormat] = useState<"jpeg" | "png">("jpeg");
  const [batch, setBatch] = useState<{ files: File[]; library: Library }>();
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const cancel = useRef<AbortController | null>(null);
  const importInput = useRef<HTMLInputElement>(null);
  const [grid, setGrid] = useState(false);
  const [curated, setCurated] = useState(false);
  const strip = useRef<HTMLDivElement>(null);
  const toolbar = useRef<HTMLDivElement>(null);
  const candidates = useMemo(() => Array.from({ length: count }, (_, n) => variation(base, n)), [count, base]);
  const { report, reasons } = useReview(candidates);
  const kept = reasons?.filter(reason => !reason).length ?? 0;
  // 已手选的作品始终可见，防止批量入库时包含藏在筛选结果之外的文件。
  const visible = candidates.map((_, i) => i).filter(i => !curated || !reasons?.[i] || chosen.includes(i));
  const active = visible.includes(index) ? index : visible[0];
  const current = candidates[active];
  const position = visible.indexOf(active);
  const { width, height } = dimensions(base.frame, edge);

  useEffect(() => {
    /** 让服务端重新验证已失效的会话。 */
    const reload = () => location.reload();
    window.addEventListener("signed-out", reload);
    return () => { window.removeEventListener("signed-out", reload); cancel.current?.abort(); };
  }, []);

  useEffect(() => {
    const film = strip.current;
    if (!grid && film) {
      const tile = film.children[position] as HTMLElement;
      const left = tile.offsetLeft, right = left + tile.offsetWidth;
      if (left < film.scrollLeft) film.scrollLeft = left - 4;
      else if (right > film.scrollLeft + film.clientWidth) film.scrollLeft = right - film.clientWidth + 4;
    }
  }, [grid, position, curated]);

  /** 切换模式时保留候选和勾选，只复位工坊自身的位置。 */
  function view(showGrid: boolean) {
    setGrid(showGrid);
    toolbar.current?.scrollIntoView({ block: "start" });
  }

  /** 一组候选共用画面参数，改动时撤下旧选择，避免上传未确认的新画面。 */
  function change(part: Partial<Recipe>) {
    const next = { ...base, ...part };
    if (next.kind !== "frost") delete next.frost;
    if (next.kind !== "silk") delete next.silk;
    setBase(next);
    setCurated(false);
    setIndex(part.seed !== undefined || part.kind ? 0 : active);
    setChosen([]); setError(""); setNotice("");
  }

  /** 切换当前图与多选互相独立，上传顺序始终为画面编号。 */
  function toggle(n: number) {
    setChosen(list => list.includes(n) ? list.filter(i => i !== n) : [...list, n].sort((a, b) => a - b));
  }

  /** 生成不与当前起点重合的一组新种子。 */
  function shuffle() {
    change({ seed: variation(base, 1 + Math.floor(Math.random() * 999998)).seed });
  }

  /** 导入单幅参数时把该作品放在第一张，后续仍可批量变化。 */
  async function restore(file: File) {
    try {
      if (file.size > 16384) throw new Error();
      change(readRecipe(await file.text()));
    } catch { setError("请使用创作工坊导出的参数文件"); }
  }

  /** 高清图串行编码，中途停止或失败不发起上传，重新进入时刷新分组与桶配置。 */
  async function produce(upload: boolean) {
    if (cancel.current || (upload && !chosen.length)) return;
    const controller = cancel.current = new AbortController();
    const signal = controller.signal;
    setError(""); setNotice(""); setBusy(upload ? "读取图库…" : "正在导出…");
    try {
      if (!upload) {
        const image = await renderFile(current, edge, format, signal);
        if (!signal.aborted) downloadImage(image, current, edge);
        return;
      }
      const library: Library = await request("library", "GET", undefined, undefined, signal);
      if (!library.categories.length) throw new Error("请先在后台新建分类");
      const files: File[] = [];
      for (const [n, i] of chosen.entries()) {
        signal.throwIfAborted();
        setBusy("生成高清图 " + (n + 1) + " / " + chosen.length);
        const file = await renderFile(candidates[i], edge, format, signal);
        if (file.size > 32 * 1024 * 1024) throw new Error("第 " + (i + 1) + " 张超过 32 MiB，请改用 JPEG 或降低分辨率");
        files.push(file);
      }
      if (!signal.aborted) setBatch({ files, library });
    } catch (e) { if (!signal.aborted) setError(message(e)); }
    finally { cancel.current = null; setBusy(""); }
  }

  const selection = <>
    <h2>候选</h2><small>已选 {chosen.length} / {visible.length}</small>
    {report && <button className={css.curate} aria-label="精选" aria-pressed={curated} disabled={!kept}
      title="按构图去重并精选，保留已选作品"
      onClick={() => { setIndex(active); setCurated(!curated); }}>精选 {reasons ? kept : "…"}</button>}
    <button onClick={() => setChosen(chosen.length === visible.length ? [] : visible)}>
      {chosen.length === visible.length ? "取消全选" : "全选"}</button>
    {!!chosen.length && chosen.length < visible.length && <button onClick={() => setChosen([])}>清空</button>}
  </>;
  const candidateList = <div ref={strip} className={grid ? css.grid : css.film} aria-label="候选画面"
    style={{ "--ratio": 1 / frames[base.frame].ratio } as React.CSSProperties}>
    {visible.map(i => <div className={css.tile} key={i}>
      <button className={css.thumb} aria-label={"预览第 " + (i + 1) + " 张"} aria-current={active === i} title={reasons?.[i]} onClick={() => {
        setIndex(i);
        if (grid) view(false);
      }}>
        <Artwork recipe={candidates[i]} edge={grid ? 432 : 256} delay={120 + i * 18} report={report} />
        <span>{String(i + 1).padStart(2, "0")}{reasons?.[i] && reasons[i] !== "候补" && " · " + reasons[i]}</span>
      </button>
      <button className={css.mark} aria-label={"选择第 " + (i + 1) + " 张"} aria-pressed={chosen.includes(i)} onClick={() => toggle(i)}>
        <Check />
      </button>
    </div>)}
  </div>;

  return <div className="admin shell">
    <fieldset className={css.workshop} disabled={!!busy}>
      <div className={css.top} ref={toolbar}>
        <div className={css.brand}>
          <a href="/admin" aria-label="返回后台" title="返回后台"><ArrowLeft /></a>
          <h1>创作工坊</h1>
        </div>
        <div className={css.tabs}>
          <button aria-pressed={!grid} onClick={() => view(false)}><SlidersHorizontal />编辑</button>
          <button aria-pressed={grid} onClick={() => view(true)}><LayoutGrid />选片</button>
        </div>
        <div className={css.actions}>
          <button className={css.download} aria-label="下载当前" onClick={() => produce(false)}>
            <Download /><span>下载当前</span>
          </button>
          <button className={css.upload} disabled={!chosen.length} onClick={() => produce(true)}>
            <Images /><span>批量</span>入库{chosen.length > 0 && " · " + chosen.length}</button>
        </div>
      </div>
      {grid ? <div className={css.sheet}>
        <div className={css.strip}>{selection}<button onClick={shuffle}><Shuffle />换一批</button></div>
        {candidateList}
      </div> : <div className={css.bench}>
        <div className={css.stage} style={{ "--tint": base.colors[1] + "22" } as React.CSSProperties}>
          <Viewer current={current} index={position} count={visible.length} selected={chosen.includes(active)}
            toggle={() => toggle(active)} step={delta => setIndex(visible[(position + visible.length + delta) % visible.length])} />
          <div className={css.tray}>
            <div className={css.strip}>{selection}
              <button title="展开选片" aria-label="展开选片" onClick={() => view(true)}><LayoutGrid /></button>
            </div>
            {candidateList}
          </div>
        </div>
        <aside className={css.controls}>
          <div className={css.heading}>
            <h2>风格</h2>
            <input hidden ref={importInput} type="file" accept=".json,application/json" onChange={e => {
              const file = e.target.files?.[0];
              if (file) restore(file);
              e.target.value = "";
            }} />
            <button title="导入参数" aria-label="导入参数" onClick={() => importInput.current?.click()}><FileUp /></button>
            <button title="导出当前参数" aria-label="导出当前参数" onClick={() =>
              download(new Blob([JSON.stringify(current, null, 2)], { type: "application/json" }), title(current) + ".json")}><FileDown /></button>
            <button title="重置参数" aria-label="重置参数" onClick={() => change(preset(base.kind))}><RotateCcw /></button>
          </div>
          <Generator base={base} current={current} change={change} />
          <Tuning base={base} change={change} />
          <div className={css.group}>
            <div className={css.line}><b>画幅</b><small>{frames[base.frame].name}</small></div>
            <div className={css.frames} role="group" aria-label="画幅">
              {(Object.keys(frames) as Recipe["frame"][]).map(frame => <button key={frame} aria-pressed={base.frame === frame}
                onClick={() => change({ frame })}>
                <span style={dimensions(frame, 21)} />{frame}
              </button>)}
            </div>
            <div className={css.line}><b>分辨率</b><small>{width} × {height}</small></div>
            <div className={css.options}>
              <div className={css.tabs} role="group" aria-label="分辨率">
                {[3840, 5120, 7680].map((value, i) => <button key={value} aria-pressed={edge === value}
                  onClick={() => setEdge(value)}>{[4, 5, 8][i]}K</button>)}
              </div>
              <select aria-label="文件格式" value={format} onChange={e => setFormat(e.target.value as typeof format)}>
                <option value="jpeg">JPEG</option><option value="png">PNG</option>
              </select>
            </div>
          </div>
          <div className={css.group}>
            <div className={css.line}><b>批量生成</b></div>
            <div className={css.options}>
              <label className={css.seed}>种子
                <input aria-label="起始种子" type="number" min={1} max={999999} key={base.seed} defaultValue={base.seed}
                  onKeyDown={e => { if (e.key === "Enter") e.currentTarget.blur(); }}
                  onBlur={e => {
                    const seed = Number(e.target.value);
                    if (e.target.validity.valid && seed && seed !== base.seed) change({ seed });
                    else e.target.value = String(base.seed);
                  }} />
              </label>
              <select aria-label="候选数量" value={count} onChange={e => {
                const size = Number(e.target.value);
                setCurated(false); setCount(size); setIndex(Math.min(active, size - 1)); setChosen(chosen.filter(i => i < size));
              }}>{[20, 30, 50].map(size => <option key={size} value={size}>{size} 张</option>)}</select>
            </div>
            <button className={css.shuffle} onClick={shuffle}><Shuffle />换一批</button>
          </div>
        </aside>
      </div>}
    </fieldset>
    {busy && <div role="status" className={"toast " + css.note}>{busy}<button onClick={() => cancel.current?.abort()}>停止</button></div>}
    {(error || notice) && <div role={error ? "alert" : "status"} className={"toast " + css.note}>{error || notice}
      <button aria-label="关闭提示" onClick={() => { setNotice(""); setError(""); }}><X /></button></div>}
    {batch && <BatchUpload library={batch.library} initial={batch.files} studioTarget={frames[base.frame].target}
      close={() => setBatch(undefined)} done={text => { setBatch(undefined); setNotice(text); setChosen([]); }} />}
  </div>;
}
