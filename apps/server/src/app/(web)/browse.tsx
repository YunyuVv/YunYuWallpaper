"use client";

import { createContext, useContext, useRef, type ReactNode, type RefObject } from "react";
import type { Page } from "./catalog";

/** 仅在本次页面导航期间记录来源和已加载列表，刷新后仍能独立查看作品。 */
type Browse = { href: string; label: string; page: Page; y: number; focus: boolean };
const Context = createContext<RefObject<Browse | null> | null>(null);

/** 保留最近一个列表，避免将大量作品和搜索条件写入分享地址。 */
export function BrowseProvider({ children }: { children: ReactNode }) {
  const browse = useRef<Browse | null>(null);
  return <Context.Provider value={browse}>{children}</Context.Provider>;
}

/** 作品翻页与返回列表共用同一份临时状态。 */
export function useBrowse() {
  return useContext(Context)!;
}
