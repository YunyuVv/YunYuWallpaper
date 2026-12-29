import { copyFile } from "node:fs/promises";

// Worker 没有仓库文件系统。将共享契约作为静态资源发布，避免运行时重新读取源码。
await copyFile(new URL("../../../packages/api-contracts/openapi.yaml", import.meta.url),
  new URL("../.open-next/assets/openapi.yaml", import.meta.url));
