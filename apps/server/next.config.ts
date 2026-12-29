import path from "node:path";
import type { NextConfig } from "next";
import { initOpenNextCloudflareForDev } from "@opennextjs/cloudflare";

// 开发模式只使用本机模拟绑定，构建及 PostgreSQL 模式不启动模拟器。
if (process.env.NODE_ENV === "development" && !process.env.DATABASE_URL) {
  // 与 Wrangler 本地迁移及 tools/publish 共用持久化目录，避免从不同工作目录启动时换库。
  const statePath = process.env.WALLPAPER_LOCAL_STATE || path.resolve(__dirname, ".wrangler/state/v3");
  initOpenNextCloudflareForDev({ remoteBindings: false, persist: { path: statePath } });
}

// pnpm 的依赖可能位于仓库根目录，独立部署产物需包含这些运行时文件。
const config: NextConfig = {
  output: "standalone",
  outputFileTracingRoot: path.resolve(__dirname, "../.."),
  poweredByHeader: false,
  devIndicators: false,
};

export default config;
