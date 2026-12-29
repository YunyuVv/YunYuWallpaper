"use client";

import Link from "next/link";
import s from "./gallery.module.css";

/** 网络和服务故障允许重试，不将上游异常详情展示给访客。 */
export default function CatalogError({ reset }: { reset: () => void }) {
  return <main className={s.site}><section className={s.message}>
    <h1>图库暂时无法连接</h1><button onClick={reset}>重新加载</button><Link href="/">返回首页</Link>
  </section></main>;
}
