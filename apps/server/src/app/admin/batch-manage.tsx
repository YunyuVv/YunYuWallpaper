import { useEffect, useRef, useState, type FormEvent } from "react";
import type { Library, Work } from "@/lib/admin";
import { Choices } from "./editor";
import { message, Modal, request, states } from "./shared";

/** 本次打开时的分页快照。上传与状态切换导致的重新排序不会改变已勾选目标。 */
type Props = { library: Library; close: () => void; done: (notice: string) => void };
const operations = { organize: "调整分类和分组", published: "批量发布", archived: "批量下架" };

/** 当前页作品独立提交，成功后锁定该行，失败项保留选择供重试。 */
export function BatchManage({ library, close, done }: Props) {
  const [mode, setMode] = useState<keyof typeof operations>("organize");
  const [selected, setSelected] = useState<string[]>([]);
  const [saved, setSaved] = useState<string[]>([]);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [error, setError] = useState("");
  const [busy, setBusy] = useState("");
  const controller = useRef<AbortController | null>(null);
  useEffect(() => () => controller.current?.abort(), []);

  /** 上下架只允许处理可转换的状态，草稿不得直接下架。 */
  function eligible(work: Work) {
    if (saved.includes(work.id)) return false;
    return mode === "organize" || (mode === "published" ? work.status !== "published" : work.status === "published");
  }
  const available = library.items.filter(eligible);
  const queue = available.filter(work => selected.includes(work.id));
  const all = !!queue.length && queue.length === available.length;

  /** 只发送增量改动，保留每张壁纸的其他字段和原有标签、专题。 */
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || !queue.length) return;
    const form = new FormData(event.currentTarget);
    const category = form.get("category") || undefined;
    const tags = form.getAll("tags"), collections = form.getAll("collections");
    if (mode === "organize" && !category && !tags.length && !collections.length) return setError("请选择分类、标签或专题");
    if (tags.length > 20 || collections.length > 20) return setError("标签和专题各最多选择 20 个");
    if (!confirm("确认对 " + queue.length + " 件作品执行「" + operations[mode] + "」？")) return;
    const signal = (controller.current = new AbortController()).signal;
    setError(""); setErrors({});
    for (const work of queue) {
      if (signal.aborted) return;
      setBusy(work.id);
      const version = { db_id: work.db_id, updated_at_ms: work.updated_at_ms };
      try {
        await request("library", "POST", mode === "organize"
          ? { action: mode, id: work.id, category, tags, collections, ...version }
          : { action: "changeStatus", id: work.id, status: mode, version }, undefined, signal);
        setSaved(ids => [...ids, work.id]);
        setSelected(ids => ids.filter(id => id !== work.id));
      } catch (e) { setErrors(current => ({ ...current, [work.id]: message(e) })); }
    }
    setBusy("");
  }

  /** 关闭时刷新当前筛选结果，避免任务执行中途翻页。 */
  function finish() {
    if (saved.length) done("已更新 " + saved.length + " 件作品");
    else close();
  }

  return <Modal title="批量管理" wide busy={!!busy} close={finish}>
    <form className="batchForm" onSubmit={submit}>
      <div className="batchBody">
        <section className="batchQueue">
          <label className="batchSelect"><input type="checkbox" checked={all} disabled={!!busy || !available.length}
            onChange={() => setSelected(all ? [] : available.map(w => w.id))} />全选本页 · {available.length} 件可选</label>
          {library.items.map(work => {
            const image = work.assets.find(a => a.role === "thumbnail");
            return <label className="batchWork" key={work.id}>
              <input type="checkbox" disabled={!!busy || !eligible(work)} checked={eligible(work) && selected.includes(work.id)}
                onChange={e => setSelected(e.target.checked ? [...selected, work.id] : selected.filter(id => id !== work.id))} />
              {image && <img loading="lazy" alt="" src={image.url} />}
              <span><strong>{work.title}</strong><small>#{work.db_id} · {library.categories.find(g => g.slug === work.category)?.name}</small>
                {errors[work.id] && <small role="alert">{errors[work.id]}</small>}</span>
              <small className={saved.includes(work.id) ? "batchSuccess" : ""}>
                {saved.includes(work.id) ? "已完成" : busy === work.id ? "处理中…" : states[work.status]}</small>
            </label>;
          })}
        </section>
        <fieldset className="fields" disabled={!!busy}>
          <label>批量操作<select value={mode} onChange={e => {
            const next = e.target.value as keyof typeof operations;
            setMode(next);
            setSelected(queue.filter(work => next === "organize" || (next === "published" ? work.status !== "published" : work.status === "published")).map(work => work.id));
            setError(""); setErrors({});
          }}>{Object.entries(operations).map(([key, text]) => <option key={key} value={key}>{text}</option>)}</select></label>
          {mode === "organize" && <>
            <label>调整分类<select name="category"><option value="">保持原分类</option>
              {library.categories.map(g => <option key={g.id} value={g.slug}>{g.name}{g.is_visible ? "" : "（隐藏）"}</option>)}
            </select></label>
            <Choices title="tags" entries={library.tags} append />
            <Choices title="collections" entries={library.collections} append />
          </>}
        </fieldset>
      </div>
      <footer>{error && <p role="alert">{error}</p>}
        <div className="batchTotals" role="status">已选 {queue.length} 件 · 完成 {saved.length} · 失败 {Object.keys(errors).length}</div>
        <button type="button" disabled={!!busy} onClick={finish}>{saved.length ? "完成" : "取消"}</button>
        <button type="submit" className={mode === "archived" ? "danger" : "primary"} disabled={!!busy || !queue.length}>
          {mode === "organize" ? "应用更改" : operations[mode]}</button>
      </footer>
    </form>
  </Modal>;
}
