import { useEffect, useRef, useState } from "react";
import { Braces, Eye, RotateCcw, SlidersHorizontal, X } from "lucide-react";
import { effectiveValue, isObject, platformNames, validateValues,
  type ConfigField, type ConfigItem, type ConfigValue, type ConfigValues, type Platform } from "@/lib/config-values";
import { message, request } from "../shared";
import s from "./page.module.css";

/** 数组和可空值使用 JSON 输入，保留编辑到一半的文本，格式错误时阻止提交。 */
function JsonInput({ value, label, update }: { value: ConfigValue; label: string; update: (value: ConfigValue) => void }) {
  const [text, setText] = useState(() => JSON.stringify(value));
  return <textarea rows={2} aria-label={label} value={text} spellCheck={false} onChange={event => {
    const input = event.currentTarget;
    setText(input.value);
    try {
      update(JSON.parse(input.value));
      input.setCustomValidity("");
    } catch { input.setCustomValidity("请输入有效的 JSON"); }
  }} />;
}

/** 覆盖项只写用户修改过的属性，移除属性后重新继承相应的默认值。 */
function Field({ schema, value, base, update }: {
  schema: ConfigField; value?: ConfigValue; base?: ConfigValue; update: (value: ConfigValue | undefined) => void;
}) {
  const inherited = value === undefined;
  const actual = inherited ? base : value;
  if (schema.type === "object" && !schema.nullable) {
    const fields = isObject(value) ? value : {};
    return <div className={s.fields}>
      {Object.entries(schema.fields).map(([key, child]) => {
        const input = <Field schema={child} value={fields[key]} base={isObject(base) ? base[key] : undefined}
          update={next => {
            const changed = { ...fields };
            if (next === undefined) delete changed[key];
            else changed[key] = next;
            update(changed);
          }} />;
        return child.type === "object"
          ? <fieldset key={key}><legend>{child.label}</legend>{input}</fieldset>
          : <div key={key}>{input}</div>;
      })}
    </div>;
  }
  if (schema.type === "boolean" && !schema.nullable) {
    return <label className={s.field}>{schema.label}
      <select value={inherited ? "" : String(value)} onChange={e => update(e.target.value === "" ? undefined : e.target.value === "true")}>
        {base !== undefined && <option value="">继承默认（{base ? "开启" : "关闭"}）</option>}
        <option value="true">开启</option><option value="false">关闭</option>
      </select>
    </label>;
  }
  return <div className={s.field}>
    <span>{schema.label}</span>
    {inherited ? <button type="button" className="bordered" onClick={() => update(base)}>单独设置</button>
      : schema.type === "array" || schema.nullable
        ? <JsonInput value={actual!} label={schema.label} update={update} />
        : schema.type === "number"
          ? <input type="number" aria-label={schema.label} min={schema.min} max={schema.max} step={schema.integer ? 1 : "any"}
            defaultValue={String(value)} required onChange={e => { if (Number.isFinite(e.target.valueAsNumber)) update(e.target.valueAsNumber); }} />
          : <input aria-label={schema.label} maxLength={schema.type === "string" ? schema.maxLength : undefined}
            value={String(value)} onChange={e => update(e.target.value)} />}
    {base !== undefined && !inherited && <button type="button" className="text" onClick={() => update(undefined)}>继承默认</button>}
  </div>;
}

/** 单独编辑一个配置项。表单和原始 JSON 共用同一份校验规则，预览只取已通过校验的值。 */
export function ConfigEditor({ item, saved, close, reload }: {
  item: ConfigItem; saved: (item: ConfigItem) => void; close: () => void; reload: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const form = useRef<HTMLFormElement>(null);
  const initial = { default_value: item.default_value, platform_values: item.platform_values };
  const [draft, setDraft] = useState<ConfigValues>(initial);
  const [raw, setRaw] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [conflict, setConflict] = useState(false);
  const [busy, setBusy] = useState(false);
  const [preview, setPreview] = useState(item.platforms[0]);
  const [resetKey, reset] = useState(0);
  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    return () => node.close();
  }, []);

  let values: ConfigValues | undefined;
  let invalid = "";
  try {
    const input = raw === null ? draft : JSON.parse(raw);
    values = validateValues(item.schema, item.platforms, input);
  } catch (e) {
    invalid = e instanceof SyntaxError ? "JSON 格式有误，请检查引号、括号和逗号" : message(e);
  }
  const changed = JSON.stringify(values) !== JSON.stringify(initial);
  const remaining = item.platforms.filter(p => !Object.hasOwn(draft.platform_values, p));

  /** 删除平台即恢复全部继承。增加对象覆盖时从空差异开始。 */
  function patch(platform: Platform, value?: ConfigValue) {
    const platform_values = { ...draft.platform_values };
    if (value === undefined) delete platform_values[platform];
    else platform_values[platform] = value;
    setDraft({ ...draft, platform_values });
    setPreview(platform);
    setError("");
  }

  /** 切换模式前保留当前所有编辑，对尚未完成的输入进行原生校验。 */
  function switchMode() {
    if (!values || !form.current?.reportValidity()) return;
    setDraft(values);
    setRaw(raw === null ? JSON.stringify(values, null, 2) : null);
  }

  /** 提交快照与版本号，冲突时保留草稿，交由管理员决定是否重新读取。 */
  async function save() {
    if (!values || !changed || busy || conflict) return;
    setBusy(true);
    setError("");
    try {
      saved(await request("config", "POST", { config_key: item.config_key, version: item.version, ...values }));
    } catch (e) {
      setConflict(e instanceof Error && e.cause === "CONFIG_CONFLICT");
      setError(message(e));
    } finally { setBusy(false); }
  }

  return <dialog ref={dialog} className={s.drawer} aria-labelledby="config-heading"
    onCancel={e => { e.preventDefault(); if (!busy) close(); }}>
    <form ref={form} onSubmit={e => { e.preventDefault(); void save(); }}>
      <header><div><h2 id="config-heading">{item.config_name}</h2><code>{item.config_key}</code></div>
        <button type="button" className="icon" aria-label="关闭" disabled={busy} onClick={close}><X /></button>
      </header>
      <fieldset disabled={busy} className={s.content}>
        <div className={s.modes}>
          <button type="button" aria-pressed={raw === null} disabled={raw !== null && !values}
            onClick={() => { if (raw !== null) switchMode(); }}><SlidersHorizontal />表单</button>
          <button type="button" aria-pressed={raw !== null} onClick={() => { if (raw === null) switchMode(); }}><Braces />JSON</button>
          {raw !== null && <button type="button" className="text" disabled={!values}
            onClick={() => setRaw(JSON.stringify(values, null, 2))}>格式化</button>}
        </div>
        {raw !== null ? <textarea aria-label="配置 JSON" className={s.json} rows={15} spellCheck={false}
          value={raw} onChange={e => { setRaw(e.target.value); setError(""); }} /> :
          <div key={resetKey}>
            <h3>默认值</h3>
            <Field schema={item.schema} value={draft.default_value}
              update={value => { if (value !== undefined) setDraft({ ...draft, default_value: value }); setError(""); }} />
            <div className={s.line}><h3>平台覆盖</h3>
              {remaining.length > 0 && <select aria-label="添加平台" value="" onChange={e => {
                if (e.target.value) patch(e.target.value as Platform, item.schema.type === "object" ? {} : draft.default_value);
              }}>
                <option value="" disabled>＋ 添加平台</option>
                {remaining.map(p => <option key={p} value={p}>{platformNames[p]}</option>)}
              </select>}
            </div>
            {remaining.length === item.platforms.length && <small>所有平台继承默认值</small>}
            {item.platforms.filter(p => Object.hasOwn(draft.platform_values, p)).map(p =>
              <fieldset className={s.override} key={p} aria-label={platformNames[p]}>
                <div className={s.line}><strong>{platformNames[p]}</strong>
                  <button type="button" className="text" aria-label={"移除" + platformNames[p] + "覆盖"} onClick={() => patch(p)}>移除覆盖</button>
                </div>
                <Field schema={item.schema} value={draft.platform_values[p]} base={draft.default_value} update={next => patch(p, next)} />
              </fieldset>)}
          </div>}
        {invalid && <p role="alert">{invalid}</p>}
        <div className={s.preview}>
          <div className={s.line}><h3><Eye />生效预览</h3>
            <select aria-label="预览平台" value={preview} onChange={e => setPreview(e.target.value as Platform)}>
              {item.platforms.map(p => <option key={p} value={p}>{platformNames[p]}</option>)}
            </select>
          </div>
          <pre aria-live="polite">{values ? JSON.stringify(effectiveValue(values, preview), null, 2) : "等待修正配置"}</pre>
        </div>
      </fieldset>
      {error && <p role="alert" className={s.feedback}>{error}</p>}
      <footer>
        {conflict ? <button type="button" className="text" onClick={reload}>放弃草稿并重新读取</button> :
          <button type="button" className="text" disabled={busy}
            onClick={() => { setDraft(initial); setRaw(null); reset(n => n + 1); setError(""); }}><RotateCcw />撤销更改</button>}
        <button type="button" className="bordered" disabled={busy} onClick={close}>取消</button>
        <button className="primary" type="submit" disabled={!changed || !values || busy || conflict}>{busy ? "保存中…" : "保存配置"}</button>
      </footer>
    </form>
  </dialog>;
}
