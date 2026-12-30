# 部署与运维

## main 自动发布

GitHub Actions 按一次推送包含的全部变更匹配路径。只改文档、素材或客户端源码不会发布图库服务。多个项目同时满足条件时分别运行。

| 推送内容 | 执行动作 |
| --- | --- |
| `apps/server/` 的 Next.js 代码、服务端共享包、根依赖清单或锁文件 | [Worker](../.github/workflows/worker.yml) 和 [Docker](../.github/workflows/api-image.yml) 分别检查、构建和发布 |
| 仅改 Dockerfile 或 `.dockerignore` | 只发布 GHCR 镜像 |
| 仅改 OpenNext、Wrangler 配置或 Worker 静态资源脚本 | 只运行 Worker 流程。生产绑定独立维护，见[生产环境](cloudflare/README.md#自动部署) |
| 仅改 Worker 或 Docker 工作流 | 只执行改动的工作流 |
| macOS 工程 `MARKETING_VERSION` 升高 | [构建 DMG](../.github/workflows/build-dmg.yml) 并创建对应 GitHub Release，详见[版本规则](macos/README.md#更新来源) |
| Windows 工程、共享图标或 Windows 工作流 | [Build Windows](../.github/workflows/build-windows.yml) 在所有分支执行离线检查和 x64 构建，上传 [Actions 程序包](../apps/windows/README.md#github-自动构建)，保留 14 天 |

两条服务端流水线互相独立。推送后可在仓库根目录执行 `gh run list --commit "$(git rev-parse HEAD)"` 查看结果。自动发布不迁移数据库、不替换 1Panel 正在运行的容器。

## 客户端

[macOS 安装与更新](macos/README.md)说明安装包命名、登录项审批、更新源和数据兼容。应用发版由 [GitHub Actions](../.github/workflows/) 处理，独立于图库服务。

## 图库服务

[API 镜像工作流](../.github/workflows/api-image.yml)独立发布 AMD64 和 ARM64 镜像。[1Panel 部署](1panel/README.md)包含版本、环境模板及数据库切换步骤。首版 1.0.0 包含后台和 API，未包含访客首页。

当前版本在同一构建产物中提供[访客网站](../docs/产品设计/README.md#访客网站) `/`、后台 `/admin` 和接口 `/api/v1`。默认访问本站图库，需切换访客页面的数据源时在构建前设置[网页图库地址](../apps/server/README.md#网页图库地址)。升级后同时验收首页、浏览器附件下载和后台登录。

| 环境 | 数据库 | 文件访问 | 运行说明 |
| --- | --- | --- | --- |
| 本地开发 | Wrangler 本地 D1 | 模拟 R2 双桶 | [首次初始化与验证](../apps/server/README.md) |
| Cloudflare Workers | D1 | 单桶原生绑定、CDN 和 S3 限时下载 | [OpenNext 构建与绑定](cloudflare/README.md) |
| Docker | PostgreSQL | R2 S3 接口 | [Compose 配置](docker/README.md) |
| 1Panel（拟部署） | 独立 PostgreSQL 库 | 现有 R2 单桶与限时下载 | [双架构镜像方案、编排模板与数据切换](1panel/README.md) |

- 构建和启动不会自动执行[数据库迁移](../apps/server/db/README.md)。先核对目标环境和现有数据，再选择对应的迁移方式。
- Node standalone 和 OpenNext 构建共用 `.next/`，在同一工作区串行执行。
- 线上先设置 CDN 路径限制并关闭 r2.dev，再开启自定义域名。签名密钥、发布令牌和 R2 写入凭据不能交给客户端。配置项见[环境样例](../apps/server/.env.example)。
- [健康检查](../docs/API接口/README.md)通过后，还要分别验证列表、详情和实际资源下载。验证发布优先使用[本地发布模式](../tools/publish/README.md)。
