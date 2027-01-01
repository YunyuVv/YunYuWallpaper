import { useEffect, useRef, useState, type FormEvent } from "react";
import { ImagePlus, Plus, Upload } from "lucide-react";
import type { Group, Kind, Library, Work } from "@/lib/admin";
import type { Manifest } from "@/lib/manifest";
import { prepare, prepareExistingPreview, transfer, type Prepared } from "./media";
import { devices, groups, message, Modal, options, request, sources, usePreference } from "./shared";

/** 对话框成功提交后统一刷新图库。 */
type Actions = { close: () => void; done: (notice: string) => void };

/** 分组标识创建后保持不变，允许客户接口长期使用原 slug。 */
export function GroupEditor({ kind, group, close, done, hasFeatured }: Actions & { kind: Kind; group?: Group; hasFeatured: boolean }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  /** 保存分组，删除时由数据库再次判断是否有引用。 */
  async function save(form?: FormData) {
    setBusy(true);
    try {
      // 首页精选使用稳定的专题标识，名称和显示开关仍可独立编辑。
      const featured = kind === "collections" && form?.has("featured");
      await request("library", "POST", form ? { action: "saveGroup", kind,
        id: group?.id ?? (featured ? "featured" : crypto.randomUUID()), createOnly: !group,
        name: form.get("name"), description: form.get("description") || undefined,
        visible: form.has("visible"), order: Number(form.get("order")) } : { action: "removeGroup", kind, id: group?.id });
      done(groups[kind] + (form ? "已保存" : "已删除"));
    } catch (e) { setError(message(e)); setBusy(false); }
  }
  return <Modal title={(group ? "编辑" : "新建") + groups[kind]} close={close} busy={busy}>
    <form onSubmit={e => { e.preventDefault(); save(new FormData(e.currentTarget)); }}>
      <div className="fields">
        <label>名称<input name="name" required maxLength={80} defaultValue={group?.name} /></label>
        {kind === "collections" && <label>简介<textarea name="description" maxLength={2000} defaultValue={group?.description ?? ""} /></label>}
        {kind !== "tags" && <div className="pair">
          <label>排序<input type="number" min="-99999" max="99999" name="order" defaultValue={group?.sort_order ?? 0} /></label>
          <div className="choices">
            <label><input type="checkbox" name="visible" defaultChecked={group ? !!group.is_visible : kind === "categories"} />显示{groups[kind]}</label>
            {kind === "collections" && !group && !hasFeatured &&
              <label><input type="checkbox" name="featured" />用作首页精选</label>}
            {kind === "collections" && group?.id === "featured" && <small>首页精选</small>}
          </div>
        </div>}
        {error && <p role="alert">{error}</p>}
      </div>
      <footer>{group && !group.used && <button type="button" className="danger" disabled={busy}
        onClick={() => { if (confirm("确定删除「" + group.name + "」？")) save(); }}>删除</button>}
        <button className="primary" disabled={busy}>保存</button></footer>
    </form>
  </Modal>;
}

/** 标签与专题使用原生复选框，支持多选与键盘操作。 */
export function Choices({ title, entries, selected, append = false }: { append?: boolean; title: "collections" | "tags"; entries: Group[]; selected?: string[] }) {
  if (!entries.length) return null;
  return <fieldset><legend>{append && (title === "tags" ? "添加" : "加入")}{groups[title]}</legend><div className="choices">
    {entries.map(row => <label key={row.id}><input type="checkbox" name={title} value={row.id}
      defaultChecked={selected?.includes(row.id)} />{row.name}</label>)}
  </div></fieldset>;
}

/** 本地文件与已有分发版本共用预览，退出时释放临时地址。 */
function Preview({ file, work }: { file?: File; work?: Work }) {
  const [url, setURL] = useState("");
  const [index, setIndex] = useState(0);
  useEffect(() => {
    if (!file) return;
    const local = URL.createObjectURL(file);
    setURL(local);
    return () => URL.revokeObjectURL(local);
  }, [file]);
  const variants = work?.assets.filter(a => a.role === "video" || a.role === "image") ?? [];
  const asset = variants[index];
  const preview = asset?.role === "image" ? work?.assets.find(a => a.target === asset.target && a.role === "preview") : null;
  const src = file ? url : preview?.url ?? asset?.url;
  return <>{src && <div className="preview">{file?.type.startsWith("video/") || asset?.role === "video"
    ? <video src={src} controls muted playsInline preload="metadata" /> : <img src={src} alt="壁纸预览" />}</div>}
    {variants.length > 1 && <select aria-label="预览规格" value={index} onChange={e => setIndex(+e.target.value)}>
      {variants.map((a, i) => <option key={i} value={i}>{devices[a.target]} · {a.role === "video" ? "视频" : "图片"} · {a.variant}</option>)}
    </select>}
    {asset && <Specs asset={asset} color={work?.dominant_color} />}
  </>;
}

/** 展示实际分发文件的像素、大小与视频轨道信息。 */
function Specs({ asset, color }: { asset: Manifest["assets"][number]; color?: string | null }) {
  return <p className="specs">{color && <i style={{ background: color }} />}{asset.width} × {asset.height} · {(asset.size_bytes / 1048576).toFixed(2)} MB
    {asset.duration_ms && <> · {(asset.duration_ms / 1000).toFixed(1)} 秒 · {asset.video_codec} · {asset.frame_rate} fps</>}</p>;
}

/** 只列出尚无资源的设备，避免通过添加入口覆盖已有版本。 */
export function missingTargets(work: Work) {
  return (Object.keys(devices) as (keyof typeof devices)[]).filter(key => !work.assets.some(a => a.target === key));
}

/** 新建、替换和追加共用文件处理。追加单独提交，不携带作品资料或上下架操作。 */
export function Editor({ work, library, done, close, many, addDevice }: Actions & { work?: Work; addDevice?: boolean; library: Library; many: (files: File[]) => void }) {
  const available = work ? missingTargets(work) : [];
  const [adding, setAdding] = useState(!!addDevice);
  const [targetDevice, setTargetDevice] = useState(available[0]);
  const [modified, setModified] = useState(false);
  const [file, setFile] = useState<File>();
  const [prepared, setPrepared] = useState<Prepared>();
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [title, setTitle] = useState(work?.title ?? "");
  const [category, setCategory] = useState(work?.category ?? library.categories[0]?.slug ?? "");
  const [device] = usePreference("target", "desktop");
  const [source] = usePreference("source", "ai");
  const categorySlug = useRef("");
  const staticOnly = work && work.assets.every(a => ["image", "preview", "thumbnail"].includes(a.role));
  const replaceable = staticOnly && new Set(work.assets.map(a => a.target)).size === 1;
  const videos = work?.assets.filter(a => a.target === "desktop" && a.role === "video") ?? [];
  const needsPreview = videos.length > 0 && !work?.assets.some(a => a.target === "desktop" && a.role === "video_preview");

  /** 针对当前版本补片，已上架的作品需明确确认后才上传和登记。 */
  async function appendPreview(original: File) {
    if (!work || !needsPreview || busy) return;
    if (modified) { setError("请先保存资料修改，再补充预览片"); return; }
    if (!confirm("为「" + work.title + "」补充视频预览片？" +
        (work.status === "published" ? "此作品已上架，预览片将同步公开。" : ""))) return;
    setBusy("正在生成预览片…");
    setError("");
    try {
      const { meta, blob, hash } = await prepareExistingPreview(original, videos);
      setBusy("正在上传预览片…");
      await request("upload", "PUT", { id: work.id, meta }, blob);
      await request("library", "POST", { action: "addVideoPreview", id: work.id, db_id: work.db_id,
        updated_at_ms: work.updated_at_ms, video_sha256: hash, preview: meta });
      done("已补充视频预览片");
    } catch (e) { setError(message(e)); setBusy(""); }
  }

  /** 删除仅限草稿和已下架静态作品，带上当前版本防止删除刚被修改的记录。 */
  async function remove() {
    if (!work || !confirm("删除「" + work.title + "」及其分发记录？私有母版会保留。")) return;
    setBusy("正在删除…");
    try {
      await request("library", "POST", { action: "delete", id: work.id, db_id: work.db_id, updated_at_ms: work.updated_at_ms });
      done("壁纸已删除");
    } catch (e) { setError(message(e)); setBusy(""); }
  }
  /** 新建时多选或拖入多张图片，整组交给队列，避免只处理第一张。 */
  function choose(files: FileList | null) {
    if (!files?.length || busy) return;
    if (!work && files.length > 1) many(Array.from(files));
    else if (files.length > 1) setError("请选择一个文件");
    else select(files[0]);
  }
  /** 文件变化后重建全部规格，不沿用旧摘要。 */
  async function select(next: File) {
    setBusy(next.type.startsWith("video/") ? "正在生成视频预览…" : "正在读取文件…");
    setError("");
    setPrepared(undefined);
    setFile(undefined);
    try {
      if (work && !next.type.startsWith("image/")) throw new Error("请选择静态图片");
      const data = await prepare(next, library.singleBucket);
      if (adding && work?.assets.some(a => a.sha256 === data.original.sha256))
        throw new Error("请选择该设备专用的图片");
      setPrepared(data);
      setFile(next);
      if (!work) setTitle(next.name.replace(/\.[^.]+$/, "").slice(0, 160));
    } catch (e) { setError(message(e)); } finally { setBusy(""); }
  }
  /** 追加只上传选定设备的资源，使用打开作品时的版本防止并发覆盖。 */
  async function append(current: Work) {
    if (!file || !prepared || !available.includes(targetDevice)) return;
    setError("");
    setBusy("正在保存…");
    try {
      const { original, assets } = await transfer(file, prepared, current.id, targetDevice, progress);
      await request("library", "POST", { action: "addTarget", id: current.id, db_id: current.db_id,
        updated_at_ms: current.updated_at_ms, target: targetDevice, original, assets });
      done("已添加" + devices[targetDevice] + "版");
    } catch (e) { setError(message(e)); setBusy(""); }
  }
  /** 文件全部传完才进入登记阶段。 */
  function progress(i: number, total: number) {
    setBusy(i === total ? "正在登记…" : "上传中 " + (i + 1) + " / " + total);
  }
  /** 逐个传输，失败保留文件和表单供原地重试。 */
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (adding && work) return append(work);
    const form = new FormData(event.currentTarget);
    const status = (event.nativeEvent as SubmitEvent).submitter?.getAttribute("value") || work?.status || "draft";
    if (status === "archived" && work?.status === "published" && !confirm("确认下架这件壁纸？")) return;
    if (!title.trim() || (!category && !String(form.get("newCategory") ?? "").trim())) {
      setError("请填写标题和分类名称");
      return;
    }
    if (form.get("url") && !/^https?:\/\//i.test(String(form.get("url")))) {
      setError("来源地址需使用 HTTP 或 HTTPS");
      return;
    }
    if (!work && status === "published" && library.categories.find(g => g.slug === category)?.is_visible === 0) {
      setError("请先显示分类或选择其他分类");
      return;
    }
    setError("");
    setBusy("正在保存…");
    try {
      let group: Pick<Group, "slug" | "name"> | undefined = library.categories.find(g => g.slug === category);
      if (!group) {
        const slug = categorySlug.current ||= crypto.randomUUID();
        const name = String(form.get("newCategory")).trim();
        await request("library", "POST", { action: "saveGroup", kind: "categories", id: slug, name, order: 0, visible: true });
        group = { name, slug };
      }
      const common = { title, source_type: form.get("source"), description: form.get("description") || undefined,
        attribution: form.get("attribution") || undefined, source_url: form.get("url") || undefined };
      const links = { status, tags: form.getAll("tags"), collections: form.getAll("collections") };
      if (work && !prepared) {
        await request("library", "POST", { action: "edit", id: work.id, ...common, ...links, category: group.slug });
      } else {
        if (!file || !prepared) throw new Error("请先选择文件");
        const slug = work?.id ?? String(form.get("slug") || prepared.slug);
        const target = work?.assets[0].target ?? form.get("target") as keyof typeof devices;
        const uploaded = await transfer(file, prepared, slug, target, progress);
        const operation = work ? { action: "replace", db_id: work.db_id, updated_at_ms: work.updated_at_ms } : { action: "create" };
        await request("library", "POST", { ...operation, ...links, item: { ...common, ...uploaded, category: { slug: group.slug, name: group.name } } });
      }
      done(status === "archived" ? "已下架" : status === "draft" ? "草稿已保存" : "已发布");
    } catch (e) { setError(message(e)); setBusy(""); }
  }
  const disabled = !!busy || (!work && !prepared);
  return <Modal wide title={adding ? "添加设备版本" : work ? "编辑壁纸" : "上传壁纸"} close={close} busy={!!busy}>
    <form onSubmit={save}>
      <div className="editor">
        <section className="file">
          <Preview file={file} work={file || adding ? undefined : work} />
          {prepared && <Specs asset={prepared.resources.at(-1)!.meta} color={prepared.color} />}
          {prepared && file?.type.startsWith("video/") && <small className="specs">
            {prepared.resources.some(r => r.meta.role === "video_preview") ? "已生成静音预览片" : "未生成预览片，仍可上传原片和封面"}
          </small>}
          {prepared && prepared.resources.length > 3 && file?.type.startsWith("image/") && <small className="specs">{prepared.resources
            .filter(r => r.meta.role === "image").map(r => r.meta.variant.replace("x", " × ")).join(" · ")}</small>}
          {(!work || replaceable || adding) && <label className={file || (work && !adding) ? "replace" : "drop"} onDragOver={e => e.preventDefault()}
            onDrop={e => { e.preventDefault(); choose(e.dataTransfer.files); }}>
            {file || (work && !adding) ? <><Upload />{file ? "重新选择" : "替换图片"}</> : <><ImagePlus /><strong>选择或拖入壁纸</strong><small>{adding ? "静态图片" : "图片或视频"} · 最大 32 MiB</small></>}
            <input type="file" multiple={!work} disabled={!!busy} accept={"image/jpeg,image/png,image/avif,image/webp" + (work ? "" : ",video/mp4,video/webm,video/quicktime")}
              onChange={e => { choose(e.target.files); e.target.value = ""; }} />
          </label>}
          {needsPreview && !adding && <label className="replace">
            <Upload />选择原视频补充预览片
            <input type="file" disabled={!!busy} accept="video/mp4,video/quicktime,video/webm"
              onChange={e => {
                const original = e.target.files?.[0];
                e.target.value = "";
                if (original) void appendPreview(original);
              }} />
          </label>}
          {work && !file && !adding && available.length > 0 && <button type="button" className="bordered"
            disabled={!!busy} onClick={() => {
              if (modified) { setError("请先保存资料修改，再添加设备版本"); return; }
              setError(""); setAdding(true);
            }}><Plus />添加设备版本</button>}
          {work && file && !adding && <button type="button" disabled={!!busy} onClick={() => {
            setFile(undefined); setPrepared(undefined); setError("");
          }}>取消替换</button>}
        </section>
        {adding && work ? <div className="fields">
          <h2>{work.title}</h2>
          <label>适用设备<select value={targetDevice} disabled={!!busy}
            onChange={e => setTargetDevice(e.target.value as keyof typeof devices)}>
            {available.map(key => <option key={key} value={key}>{devices[key]}</option>)}
          </select></label>
          <small>已有版本 · {[...new Set(work.assets.map(a => devices[a.target]))].join("、")}</small>
        </div> : <div className="fields" onChange={() => setModified(true)}>
          <label>标题<input required maxLength={160} value={title} onChange={e => setTitle(e.target.value)} /></label>
          {prepared && !work && file?.type.startsWith("image/") && <label>作品标识<input key={prepared.slug}
            name="slug" required maxLength={80} defaultValue={prepared.slug} pattern="[a-z0-9]+(-[a-z0-9]+)*"
            title="使用小写字母、数字和单个短横线分隔" /></label>}
          <div className="pair"><label>分类<select value={category} onChange={e => setCategory(e.target.value)}>
            {library.categories.map(g => <option key={g.id} value={g.slug}>{g.name}{g.is_visible ? "" : "（隐藏）"}</option>)}
            <option value="">＋ 新建分类</option></select></label>
            <label>来源<select name="source" key={source} defaultValue={work?.source_type ?? source}>{options(sources)}</select></label></div>
          {!category && <label>新分类名称<input name="newCategory" maxLength={80} required /></label>}
          {!work && <label>适用设备<select key={device} defaultValue={device} name="target">{options(devices)}</select></label>}
          <Choices title="tags" entries={library.tags} selected={work?.tags} />
          <Choices title="collections" entries={library.collections} selected={work?.collections} />
          <label>描述<textarea rows={2} name="description" maxLength={2000} defaultValue={work?.description ?? ""} /></label>
          <details><summary>署名与链接</summary>
            <label>署名<input name="attribution" maxLength={500} defaultValue={work?.attribution ?? ""} /></label>
            <label>来源地址<input name="url" type="url" maxLength={2048} defaultValue={work?.source_url ?? ""} /></label>
          </details>
        </div>}
      </div>
      <footer>{error && <p role="alert">{error}</p>}{busy && <span role="status">{busy}</span>}
        {adding && work ? <>
          <button type="button" disabled={!!busy} onClick={close}>取消</button>
          <button className="primary" disabled={!!busy || !prepared || !targetDevice}>
            {work.status === "published" ? "添加并发布" : "添加版本"}
          </button>
        </> : <>
        {staticOnly && work.status !== "published" &&
          <button type="button" className="danger" disabled={!!busy} onClick={remove}>删除壁纸</button>}
        {work?.status !== "published" &&
          <button disabled={disabled} value={work?.status ?? "draft"}>{work?.status === "archived" ? "保存修改" : "存为草稿"}</button>}
        <button disabled={disabled} className="primary" value="published">{work?.status === "published" ? "保存修改" : "发布壁纸"}</button>
        {work?.status === "published" && <button className="danger" value="archived" disabled={disabled}>下架</button>}
        </>}
      </footer>
    </form>
  </Modal>;
}
