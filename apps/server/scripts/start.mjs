import { cpSync } from "node:fs";

// 本机启动与开发服务共用端口，允许独立运行环境显式设置 PORT。
process.env.PORT ||= "16666";
process.env.HOSTNAME ||= "127.0.0.1";

// 本机直接运行 standalone 时补齐页面资源。Docker 在镜像构建时单独复制这两个目录。
const root = ".next/standalone/apps/server";
for (const directory of ["public", ".next/static"]) {
  cpSync(directory, root + "/" + directory, { recursive: true });
}
await import("../.next/standalone/apps/server/server.js");
