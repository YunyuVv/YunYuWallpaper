"use client";

import { useEffect, useState, type ReactNode } from "react";
import { watchWebSupport } from "@/lib/support-client";

/** 首次确认开启后才挂载官方脚本。已加载的网页通过组件接口切换显隐，避免重复初始化。 */
export function SupportGate({ children }: { children: ReactNode }) {
  const [enabled, setEnabled] = useState(false);
  useEffect(() => watchWebSupport(setEnabled), []);
  return enabled ? children : null;
}
