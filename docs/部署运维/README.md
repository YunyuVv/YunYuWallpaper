# 部署与运维

## 客户端

[macOS 安装与更新](macOS安装与更新.md)说明安装包命名、登录项审批、更新源和数据兼容。应用发版由 [GitHub Actions](../../.github/workflows/) 处理，独立于图库服务。

## 图库服务

| 环境 | 数据库 | 文件访问 | 运行说明 |
| --- | --- | --- | --- |
| 本地开发 | Wrangler 本地 D1 | 模拟 R2 双桶 | [首次初始化与验证](../../apps/server/README.md) |
| Cloudflare Workers | D1 | R2 原生绑定 | [OpenNext 构建与绑定](../../deploy/cloudflare/README.md) |
| Docker | PostgreSQL | R2 S3 接口 | [Compose 配置](../../deploy/docker/README.md) |

- 构建和启动不会自动执行[数据库迁移](../../apps/server/db/README.md)。先核对目标环境和现有数据，再选择对应的迁移方式。
- Node standalone 和 OpenNext 构建共用 `.next/`，在同一工作区串行执行。
- 对外只配置公开桶的 HTTPS 域名。私有桶、发布令牌和 R2 写入凭据不能交给客户端。配置项见[环境样例](../../apps/server/.env.example)。
- [健康检查](../API接口/README.md)通过后，还要分别验证列表、详情和实际资源下载。验证发布优先使用[本地发布模式](../../tools/publish/README.md)。
