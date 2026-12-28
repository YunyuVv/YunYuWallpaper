import path from "node:path";
import type { NextConfig } from "next";
import { initOpenNextCloudflareForDev } from "@opennextjs/cloudflare";

// 开发模式只使用本机模拟绑定，构建及 PostgreSQL 模式不启动模拟器。
if (process.env.NODE_ENV === "development" && !process.env.DATABASE_URL) {
  const path = process.env.WALLPAPER_LOCAL_STATE;
  initOpenNextCloudflareForDev({ remoteBindings: false, persist: path ? { path } : true });
}

// pnpm 的依赖可能位于仓库根目录，独立部署产物需包含这些运行时文件。
const config: NextConfig = {
  output: "standalone",
  outputFileTracingRoot: path.resolve(__dirname, "../.."),
  poweredByHeader: false,
};

export default config;
