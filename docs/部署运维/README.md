# 服务部署

两种方式共用 [Next.js 源码](../../apps/server/)。[Docker](../../deploy/docker/) 使用 Node.js standalone 产物，[Cloudflare Workers](../../deploy/cloudflare/) 使用 OpenNext 产物。两次构建都使用 `.next/`，在同一工作区串行执行。

macOS 安装包继续使用仓库根目录下的 [GitHub Actions 工作流](../../.github/workflows/)，与 API 服务分开发版。
