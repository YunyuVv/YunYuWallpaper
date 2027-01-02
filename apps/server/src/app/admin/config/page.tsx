"use client";

import { useEffect, useState } from "react";
import { ArrowLeft, Check, Pencil, RefreshCw, Search, Settings2 } from "lucide-react";
import { configChanged, effectiveValue, isObject, platformNames, type ConfigItem, type ConfigValue, type Platform } from "@/lib/config-values";
import { Brand, Login } from "../login";
import { message, options, request } from "../shared";
import { ConfigEditor } from "./editor";
import "../admin.css";
import s from "./page.module.css";

const types = { object: "对象", array: "数组", boolean: "布尔值", number: "数字", string: "文本" };

/** 开关既可以独立存在，也可以作为模块内的 enabled 属性。 */
function enabled(value: ConfigValue) {
  return isObject(value) ? value.enabled : value;
}

/** 空对象也沿用默认值。显式写入的开关即使与默认值相同也保留覆盖标记。 */
function inherits(item: ConfigItem, platform: Platform) {
  const patch = item.platform_values[platform];
  return patch === undefined || (isObject(item.default_value) && isObject(patch) && !Object.keys(patch).length);
}

/** 列表只呈现最常用的开关和简短值，复杂配置可在编辑器中完整查看。 */
function summary(value: ConfigValue) {
  const flag = enabled(value);
  if (typeof flag === "boolean") return <span className={s.state} data-enabled={flag}>{flag ? "开启" : "关闭"}</span>;
  if (isObject(value)) return Object.keys(value).length + " 个字段";
  if (Array.isArray(value)) return value.length + " 项";
  return String(value) || "空字符串";
}

/** 管理页只获取已注册的配置，筛选和预览不触发写入。 */
export default function ConfigPage() {
  const [items, setItems] = useState<ConfigItem[]>();
  const [editing, setEditing] = useState<ConfigItem>();
  const [signedOut, setSignedOut] = useState(false);
  const [revision, refresh] = useState(0);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [query, search] = useState("");
  const [group, setGroup] = useState("");
  const [type, setType] = useState("");
  const [platform, setPlatform] = useState<Platform | "">("");
  const [state, setState] = useState("");

  useEffect(() => {
    if (signedOut) return;
    const controller = new AbortController();
    /** 会话过期时清除当前编辑内容和列表。 */
    function reset() { setItems(undefined); setEditing(undefined); setSignedOut(true); }
    window.addEventListener("signed-out", reset);
    setError("");
    setItems(undefined);
    request("config", "GET", undefined, undefined, controller.signal)
      .then(data => { if (!controller.signal.aborted) setItems(data.items); })
      .catch(e => { if (!controller.signal.aborted) setError(message(e)); });
    return () => {
      controller.abort();
      window.removeEventListener("signed-out", reset);
    };
  }, [revision, signedOut]);

  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(""), 2800);
    return () => clearTimeout(timer);
  }, [notice]);

  /** 服务端确认后替换该行，并通知当前页面订阅该配置的模块。 */
  function saved(item: ConfigItem) {
    setItems(current => current?.map(row => row.config_key === item.config_key ? item : row));
    setEditing(undefined);
    setNotice(item.config_name + "已保存");
    window.dispatchEvent(new Event(configChanged(item.config_key)));
  }

  if (signedOut) return <Login enter={() => setSignedOut(false)} />;
  const groups = [...new Set(items?.map(item => item.config_group))];
  const rows = items?.filter(item => {
    if (group && item.config_group !== group || type && type !== item.value_type) return false;
    if (platform && !item.platforms.includes(platform)) return false;
    if (state && !(platform ? [platform] : item.platforms).some(p => enabled(effectiveValue(item, p)) === (state === "on"))) return false;
    return (item.config_name + " " + item.config_key).toLowerCase().includes(query.trim().toLowerCase());
  });
  return <div className={"admin " + s.page}>
    <header><a href="/admin"><Brand /></a><a href="/admin"><ArrowLeft />返回后台</a></header>
    <main>
      <div className={s.title}><h1>系统配置</h1>
        <button className="bordered" disabled={!items && !error} onClick={() => refresh(n => n + 1)}><RefreshCw />刷新</button>
      </div>
      <div className={s.filters}>
        <label className="search"><Search /><input type="search" aria-label="搜索配置" value={query}
          onChange={e => search(e.target.value)} placeholder="搜索名称或配置标识" /></label>
        <select aria-label="配置分组" value={group} onChange={e => setGroup(e.target.value)}>
          <option value="">全部分组</option>{groups.map(name => <option key={name}>{name}</option>)}
        </select>
        <select aria-label="配置类型" value={type} onChange={e => setType(e.target.value)}>
          <option value="">全部类型</option>{options(types)}
        </select>
        <select aria-label="适用平台" value={platform} onChange={e => setPlatform(e.target.value as Platform | "")}>
          <option value="">全部平台</option>{options(platformNames)}
        </select>
        <select aria-label="生效状态" value={state} onChange={e => setState(e.target.value)}>
          <option value="">全部状态</option><option value="on">已开启</option><option value="off">已关闭</option>
        </select>
      </div>
      {error ? <p className="error" role="alert">{error}</p> : !rows ? <p role="status">正在读取…</p> :
        <section className={s.list} aria-label="配置列表">
          <div className={s.head}><span>配置名称</span><span>分组 / 类型</span><span>默认值</span>
            <span>平台生效值</span><span>更新时间</span><span>操作</span></div>
          {rows.map(item => <div className={s.row} key={item.config_key}>
            <div><strong>{item.config_name}</strong><code>{item.config_key}</code></div>
            <div>{item.config_group}<small>{types[item.value_type]}</small></div>
            <div><span className={s.mobile}>默认值</span>{summary(item.default_value)}</div>
            <div className={s.platforms}>{item.platforms.filter(p => !platform || p === platform).map(p =>
              <span key={p}>{platformNames[p]} {summary(effectiveValue(item, p))}
                {inherits(item, p) && <small>继承</small>}</span>)}</div>
            <time dateTime={new Date(item.updated_at_ms).toISOString()}>{new Date(item.updated_at_ms).toLocaleString("zh-CN", { hour12: false })}</time>
            <button className="text" aria-label={"编辑" + item.config_name} onClick={() => setEditing(item)}><Pencil />编辑</button>
          </div>)}
          {!rows.length && <div className={s.empty}><Settings2 />暂无匹配配置</div>}
        </section>}
      {notice && <div className={s.notice} role="status"><Check />{notice}</div>}
      {editing && <ConfigEditor item={editing} close={() => setEditing(undefined)} saved={saved}
        reload={() => { setEditing(undefined); refresh(n => n + 1); }} />}
    </main>
  </div>;
}
