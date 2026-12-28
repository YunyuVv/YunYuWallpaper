import { defineCloudflareConfig } from "@opennextjs/cloudflare";

// 基础 API 不依赖持久化缓存，构建时无需绑定生产存储桶。
export default defineCloudflareConfig();
