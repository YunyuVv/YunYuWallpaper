import { useEffect, useRef, useState } from "react";
import { Check, ImagePlus, RotateCw, X } from "lucide-react";
import { imageSlug } from "../../../../../packages/media-processing/image.mjs";
import type { Library } from "@/lib/admin";
import { Choices } from "./editor";
import { inspectImage, prepare, transfer, type Inspection } from "./media";
import { devices, message, Modal, options, request, sources, usePreference } from "./shared";

/** 成功项不可重提，失败项保留原文件、作品标识及上次提交意图。 */
type Entry = {
  id: string; file: File; title: string; category: string; info?: Inspection;
  sameBatch?: boolean; state: "reading" | "ready" | "skipped" | "saving" | "failed" | "saved";
  note: string; intent?: "draft" | "published";
};
/** 查重只返回管理员需要核对的标题和作品标识。 */
type Match = { sha256: string; id: string; title: string };
/** 批量上传既可以直接打开，也可以承接单件表单中的多选。 */
type Props = { library: Library; initial: File[]; close: () => void; done: (notice: string) => void;
  studioTarget?: keyof typeof devices };

/** 图片列表只挂载小图，移除文件或退出弹窗时立即回收临时地址。 */
function Miniature({ info }: { info: Inspection }) {
  const [url, setURL] = useState("");
  useEffect(() => {
    const src = URL.createObjectURL(info.thumb.blob);
    setURL(src);
    return () => URL.revokeObjectURL(src);
  }, [info]);
  return <div className="miniature" style={{ backgroundColor: info.thumb.color }}>
    {url && <img src={url} alt="" />}<i title={info.thumb.color} style={{ backgroundColor: info.thumb.color }} />
  </div>;
}

/** 同批与图库分别查重，逐件完成编码、上传和登记，不同时持有多套 4K 成品。 */
export function BatchUpload({ library, initial, close, done, studioTarget }: Props) {
  const [rows, setRows] = useState<Entry[]>([]);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [category, setCategory] = useState(library.categories.find(g => g.is_visible)?.slug ?? library.categories[0]?.slug ?? "");
  const [device] = usePreference("target", "desktop");
  const [source] = usePreference("source", "ai");
  const form = useRef<HTMLFormElement>(null);
  const abort = useRef<AbortController | null>(null);
  const stop = useRef(false);
  const [progress, setProgress] = useState(0);
  const pending = rows.filter(row => row.state === "ready" || row.state === "failed");
  const saved = rows.filter(row => row.state === "saved").length;
  const skipped = rows.filter(row => row.state === "skipped").length;
  const failures = rows.filter(row => row.state === "failed").length;
  const categories = library.categories.map(g => <option key={g.slug} value={g.slug}>{g.name}{g.is_visible ? "" : "（隐藏）"}</option>);

  useEffect(() => {
    // 避免开发模式重复挂载时启动两次解码，注销导致的卸载也会停止后续请求。
    const timer = setTimeout(() => { if (initial.length) add(initial); }, 0);
    return () => { clearTimeout(timer); abort.current?.abort(); };
  }, [initial]);

  /** 每次只修改指定行，让其他作品的输入及完成状态保持不变。 */
  function patch(id: string, changes: Partial<Entry>) {
    setRows(list => list.map(row => row.id === id ? { ...row, ...changes } : row));
  }

  /** 移除尚未提交的首份文件时，让下一份相同图片接替它，提交时仍会核对服务端摘要。 */
  function remove(row: Entry) {
    const remaining = rows.filter(entry => entry.id !== row.id);
    const next = row.info && row.state !== "skipped" &&
      remaining.find(entry => entry.sameBatch && entry.info?.original.sha256 === row.info?.original.sha256);
    setRows(remaining.map(entry => entry === next ? { ...entry, sameBatch: false, state: "ready", note: "待上传" } : entry));
  }

  /** 分段查询母版索引，避免超过 D1 单条查询参数上限。 */
  async function lookup(hashes: string[], signal: AbortSignal) {
    const result = new Map<string, Match>();
    for (let i = 0; i < hashes.length; i += 80) {
      const data = await request("library", "POST", { action: "checkImages", hashes: hashes.slice(i, i + 80) }, undefined, signal);
      for (const item of data.matches as Match[]) result.set(item.sha256, item);
    }
    return result;
  }

  /** 先在本地读取原始像素、颜色和摘要，预检仅提交摘要。 */
  async function add(files: File[]) {
    if (busy || !files.length) return;
    const controller = abort.current = new AbortController();
    const entries: Entry[] = files.map(file => ({ file, id: imageSlug(), category: "",
      title: file.name.replace(/\.[^.]+$/, "").slice(0, 160), state: "reading", note: "等待读取" }));
    const seen = new Set(rows.flatMap(row => row.info && row.state !== "skipped" ? [row.info.original.sha256] : []));
    const checks = new Map<string, string>();
    setRows(list => [...list, ...entries]);
    setError(""); setBusy("reading"); setProgress(0);
    try {
      for (const [i, row] of entries.entries()) {
        if (controller.signal.aborted) return;
        try {
          const info = await inspectImage(row.file);
          const hash = info.original.sha256;
          if (seen.has(hash)) patch(row.id, { info, sameBatch: true, state: "skipped", note: "同批重复" });
          else {
            seen.add(hash);
            checks.set(hash, row.id);
            patch(row.id, { info, state: "ready", note: "待上传" });
          }
        } catch (e) { patch(row.id, { state: "failed", note: message(e) }); }
        setProgress((i + 1) / entries.length);
      }
      const matches = await lookup([...checks.keys()], controller.signal);
      for (const [hash, duplicate] of matches) {
        patch(checks.get(hash)!, { state: "skipped", note: "已存在 · " + duplicate.title });
      }
    } catch (e) { setError("查重失败，提交时将重新检查。" + message(e)); }
    finally { setBusy(""); }
  }

  /** 只重新提交尚未完成的行，校验失败时继续下一张，已提交项不参与任何后续写入。 */
  async function save(intent: "draft" | "published", only?: Entry) {
    const queue = only ? [only] : pending.filter(row => row.info);
    if (busy || !queue.length || !form.current) return;
    const fields = new FormData(form.current);
    const tags = fields.getAll("tags"), collections = fields.getAll("collections");
    if (tags.length > 20 || collections.length > 20) return setError("标签和专题各最多选择 20 个");
    if (intent === "published" && !confirm("确认发布所选的 " + queue.length + " 张图片？")) return;
    const controller = abort.current = new AbortController();
    const signal = controller.signal;
    stop.current = false;
    setError(""); setProgress(0); setBusy("saving");
    try {
      const matches = await lookup(queue.map(row => row.info!.original.sha256), signal);
      for (const [index, row] of queue.entries()) {
        if (stop.current || signal.aborted) break;
        const info = row.info!;
        const group = library.categories.find(g => g.slug === (row.category || category));
        try {
          const existing = matches.get(info.original.sha256);
          if (existing) {
            // 登记成功但响应丢失时，重试可识别自己刚创建的作品。
            patch(row.id, existing.id === row.id ? { state: "saved", note: "已登记" } :
              { state: "skipped", note: "已存在 · " + existing.title });
            continue;
          }
          if (!row.title.trim()) throw new Error("请填写标题");
          if (!group) throw new Error("请选择分类");
          if (intent === "published" && !group.is_visible) throw new Error("请改用可见分类");
          patch(row.id, { state: "saving", note: "生成规格…", intent });
          const data = await prepare(row.file, library.singleBucket, info, row.id);
          signal.throwIfAborted();
          const uploaded = await transfer(row.file, data, row.id, fields.get("target") as keyof typeof devices,
            (n, total) => {
              patch(row.id, { note: n === total ? "正在登记" : "上传 " + n + " / " + total });
              setProgress((index + (n + 1) / (total + 2)) / queue.length);
            }, signal);
          await request("library", "POST", { action: "create", status: intent, tags, collections,
            item: { ...uploaded, title: row.title.trim(), source_type: fields.get("source"),
              category: { slug: group.slug, name: group.name } } }, undefined, signal);
          patch(row.id, { state: "saved", category: group.slug, note: intent === "draft" ? "已存草稿" : "已发布" });
        } catch (e) {
          if (signal.aborted) break;
          // 历史母版可能到上传阶段才补齐摘要，此时也应跳过，不要求用户反复重试。
          const note = message(e);
          patch(row.id, { state: e instanceof Error && e.cause === "duplicate_image" ? "skipped" : "failed", note, intent });
        } finally { setProgress((index + 1) / queue.length); }
      }
    } catch (e) { setError(message(e)); }
    finally { setBusy(""); }
  }

  /** 关闭后只刷新一次。未完成作品需要明确确认才能丢弃。 */
  function finish() {
    if (pending.length && !confirm("仍有 " + pending.length + " 张未完成，确认退出队列？")) return;
    if (saved) done("已保存 " + saved + " 张壁纸");
    else close();
  }

  const canSave = !busy && !!category && pending.some(row => row.info);
  return <Modal wide title="批量上传" busy={!!busy} close={finish}>
    <form className="batchForm" ref={form} onSubmit={e => e.preventDefault()}>
      <div className="batchBody">
        <section className="batchQueue" onDragOver={e => e.preventDefault()}
          onDrop={e => { e.preventDefault(); add(Array.from(e.dataTransfer.files)); }}>
          <label className={"batchDrop" + (rows.length ? " compact" : "")}>
            <ImagePlus /><strong>{rows.length ? "继续添加图片" : "选择或拖入多张图片"}</strong>
            {!rows.length && <small>JPEG、PNG、WebP、AVIF · 每张最大 32 MiB</small>}
            <input type="file" multiple accept="image/jpeg,image/png,image/webp,image/avif" disabled={!!busy}
              onChange={e => { add(Array.from(e.target.files ?? [])); e.target.value = ""; }} />
          </label>
          {rows.map(row => {
            const locked = !!busy || row.state === "saved" || row.state === "skipped";
            return <div key={row.id} className="batchRow" data-state={row.state}>
              {row.info ? <Miniature info={row.info} /> : <div className="miniature"><ImagePlus /></div>}
              <div className="batchMeta">
                <input aria-label={row.file.name + " 标题"} title={row.file.name} maxLength={160} value={row.title}
                  disabled={locked} onChange={e => patch(row.id, { title: e.target.value })} />
                <small>{row.info && row.info.width + " × " + row.info.height + " · "}{(row.file.size / 1048576).toFixed(2)} MiB</small>
              </div>
              <div className="batchResult">
                <select aria-label={row.file.name + " 分类"} disabled={locked} value={row.category}
                  onChange={e => patch(row.id, { category: e.target.value })}>
                  <option value="">{library.categories.find(g => g.slug === category)?.name || "未选分类"} · 统一</option>{categories}
                </select>
                <small>{row.state === "saved" && <Check />}{row.note}</small>
              </div>
              <div className="batchActions">
                {row.state === "failed" && row.info && <button type="button" className="icon" disabled={!!busy}
                  title="重试" aria-label={"重试 " + row.title} onClick={() => save(row.intent ?? "draft", row)}><RotateCw /></button>}
                {row.state !== "saved" && <button type="button" className="icon" disabled={!!busy}
                  aria-label={"移除 " + row.title} onClick={() => remove(row)}><X /></button>}
              </div>
            </div>;
          })}
        </section>
        <fieldset className="fields" disabled={!!busy}>
          <label>统一分类<select value={category} onChange={e => setCategory(e.target.value)}>
            {!category && <option value="">请先新建分类</option>}{categories}</select></label>
          <div className="pair"><label>适用设备<select name="target" defaultValue={studioTarget ?? device}>{options(devices)}</select></label>
            <label>来源<select name="source" defaultValue={studioTarget ? "original" : source}>{options(sources)}</select></label></div>
          <Choices title="tags" entries={library.tags} />
          <Choices title="collections" entries={library.collections} />
        </fieldset>
      </div>
      <footer>
        {error && <p role="alert">{error}</p>}
        <div className="batchTotals" role="status">
          {busy ? <><progress value={progress} max={1} />{busy === "reading" ? "读取图片" : "处理进度"} {Math.floor(progress * 100)}%</>
            : <>共 {rows.length} 张 · 完成 {saved} · 跳过 {skipped} · 失败 {failures}</>}
        </div>
        {busy === "saving" ? <button type="button" onClick={() => { stop.current = true; setBusy("stopping"); }}>当前完成后停止</button>
          : busy === "stopping" ? <span>正在停止…</span>
          : rows.length && !pending.length && !busy ? <button type="button" className="primary" onClick={finish}>完成</button>
          : <><button type="button" disabled={!canSave} onClick={() => save("draft")}>存为草稿</button>
            <button type="button" className="primary" disabled={!canSave} onClick={() => save("published")}>批量发布</button></>}
      </footer>
    </form>
  </Modal>;
}
