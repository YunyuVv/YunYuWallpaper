"use client";

import { useEffect, useState } from "react";
import { ArrowLeft, ChevronLeft, ChevronRight, Database, LockKeyhole, RefreshCw, Table2 } from "lucide-react";
import type { TablePage } from "@/lib/table-browser";
import { Brand, Login } from "../login";
import { message, request } from "../shared";
import "../admin.css";
import styles from "./page.module.css";

/** 保留原始字段值，单独标识数据库空值和空字符串。 */
function cell(value: unknown) {
  if (value === null) return <small>NULL</small>;
  if (value === "") return <small>""</small>;
  return typeof value === "object" ? JSON.stringify(value) : String(value);
}

/** 横向滚动只发生在数据区，表头和翻页控件独立于长字段。 */
function Records({ data }: { data: TablePage }) {
  return <div className={styles.scroll} tabIndex={0} role="region" aria-label={data.table + " 表内容"}>
    <table aria-label={data.table}>
      <thead><tr><th scope="col">#</th>{data.columns.map(name => <th key={name} scope="col">{name}</th>)}</tr></thead>
      <tbody>{data.rows.map((row, index) => <tr key={index}>
        <th scope="row">{(data.page - 1) * data.size + index + 1}</th>
        {data.columns.map(name => <td key={name}>{cell(row[name])}</td>)}
      </tr>)}</tbody>
    </table>
    {!data.total && <p className={styles.empty}>暂无数据</p>}
  </div>;
}

/** 独立的只读页面复用管理会话，切换表或页码后仅接受最近一次查询结果。 */
export default function DatabasePage() {
  const [signedOut, setSignedOut] = useState(false);
  const [data, setData] = useState<TablePage>();
  const [query, setQuery] = useState({ table: "", page: 1, size: 20 });
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  useEffect(() => {
    /** 会话过期后撤下所有已读记录。 */
    function signOut() {
      setData(undefined);
      setQuery({ table: "", page: 1, size: 20 });
      setSignedOut(true);
    }
    window.addEventListener("signed-out", signOut);
    return () => window.removeEventListener("signed-out", signOut);
  }, []);
  useEffect(() => {
    if (signedOut) return;
    let active = true;
    const params = new URLSearchParams({ page: String(query.page), size: String(query.size) });
    if (query.table) params.set("table", query.table);
    setLoading(true); setError("");
    request("database?" + params).then((result: TablePage) => {
      if (active) setData(result);
    }).catch(e => { if (active) setError(message(e)); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [query, signedOut]);

  /** 切换数据表从第一页开始，翻页使用服务端校正过的实际页码。 */
  function select(table: string, page = 1, size = query.size) {
    setQuery({ table, page, size });
  }
  if (signedOut) return <Login enter={() => setSignedOut(false)} />;
  const table = query.table || data?.table || "";
  return <div className={"admin " + styles.browser}>
    <header><a href="/admin"><Brand /></a><a href="/admin"><ArrowLeft />返回后台</a></header>
    <main>
      <div className={styles.heading}><h1>数据库</h1><span><LockKeyhole />只读</span>
        <button className="bordered" disabled={loading} onClick={() => select(data?.table ?? "", data?.page)}>
          <RefreshCw />刷新</button>
      </div>
      <div className={styles.layout}>
        <aside>
          <h2><Database />数据表 <small>{data?.tables.length}</small></h2>
          {data?.tables.map(name => <button key={name} aria-current={table === name ? "true" : undefined}
            onClick={() => select(name)}><Table2 />{name}</button>)}
        </aside>
        <select className={styles.selector} aria-label="选择数据表" value={table} onChange={e => select(e.target.value)}>
          {data?.tables.map(name => <option key={name}>{name}</option>)}
        </select>
        <section aria-busy={loading}>
          {loading ? <p className={styles.empty}>正在读取…</p> : error ?
            <p role="alert" className={styles.empty}>{error}<button className="text" onClick={() => select("")}>重新加载</button></p> :
            data && <>
              <div className={styles.title}><h2>{data.table}</h2><small>{data.columns.length} 列</small></div>
              <Records data={data} />
              <footer>
                <span>共 {data.total} 条</span>
                <select aria-label="每页条数" value={data.size} onChange={e => select(table, 1, Number(e.target.value))}>
                  {[20, 50, 100].map(n => <option key={n} value={n}>{n} 条 / 页</option>)}
                </select>
                <div className={styles.pager}>
                  <button className="icon bordered" aria-label="上一页" disabled={data.page <= 1}
                    onClick={() => select(table, data.page - 1)}><ChevronLeft /></button>
                  <span aria-live="polite">{data.page} / {data.pages}</span>
                  <button className="icon bordered" aria-label="下一页" disabled={data.page >= data.pages}
                    onClick={() => select(table, data.page + 1)}><ChevronRight /></button>
                </div>
              </footer>
            </>}
        </section>
      </div>
    </main>
  </div>;
}
