# Cloudflare Workers

管理账号、DNS、D1 和 R2 前先看[Cloudflare 操作指南](操作指南.md)。全局 `cf` 用于平台资源管理，本项目继续用 OpenNext 和 Wrangler 构建、预览与部署。

从仓库根目录使用 pnpm 安装锁定的依赖。构建与预览命令只针对 [apps/server](../../apps/server/)，不调用部署命令。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm build:cloudflare
pnpm --filter @wallpaper/server preview:cloudflare
```

在预览输出的本地地址访问 `/api/v1/health`。Workers 配置放在 [wrangler.jsonc](../../apps/server/wrangler.jsonc)，构建适配放在 [open-next.config.ts](../../apps/server/open-next.config.ts)。若修改 Worker 名称，同时修改自引用服务名。当前健康检查无需生产密钥。

扩展前核对 [OpenNext 的 Next.js 支持范围](https://opennext.js.org/cloudflare)，数据库连接和存储绑定按部署环境配置。

## 自动部署

正式发布统一走 Git。推送到 `main` 且命中[发布路径](../README.md#main-自动发布)后，[GitHub Actions 的 Deploy Worker](../../.github/workflows/worker.yml) 自动构建并发布到 Cloudflare。只改文档或客户端不会触发。无需另开 Workers Builds。

1. 在仓库根目录完成[本地验证](../../AGENTS.md#3-开发与验证)，核对本次变更、已有暂存内容和待推送提交。只提交发布所需的文件，包含新增源码、共享包和契约变更。
2. 在 `main` 上执行 `git commit` 后用 `git push origin main` 推送。用以下命令找到本次提交对应的运行记录，将 `<run-id>` 替换为该记录的 ID。

```sh
gh run list --workflow worker.yml --commit "$(git rev-parse HEAD)"
gh run watch <run-id> --exit-status
```

3. 确认工作流成功并验收本次改动的线上功能。未触发时核对分支、提交 SHA 和路径。失败时检查日志，修复代码后重新提交、推送。不要从本机直接上传 Worker 或切换生产流量。

工作流串行发布，先执行类型检查、测试、OpenNext 构建和契约比对，再用 Wrangler `versions upload` 上传版本、`versions deploy` 将流量切到本次返回的版本 ID。仅发布已有 Worker 的应用及绑定，域名、触发器和数据库迁移单独管理。

GitHub 的 `cloudflare-production` 环境只允许 `main` 分支。仅上传步骤读取两个环境密钥。

- `CLOUDFLARE_API_TOKEN` 使用目标账号的 Workers Scripts Write 权限。轮换时先保存新令牌，验证发布后再撤销旧令牌。参见 [Cloudflare 的 GitHub Actions 配置](https://developers.cloudflare.com/workers/ci-cd/external-cicd/github-actions/)。
- `WORKER_BINDINGS_JSON` 保存下节的生产配置。只同步必要的绑定和路径，不包含管理密码、R2 访问密钥、发布令牌。账号、域名、绑定或兼容日期变更后，在仓库根目录重新同步。生产参数不会从本地模拟配置自动推断。

```sh
jq -ce '{account_id,name,main,assets,compatibility_date,compatibility_flags,workers_dev,preview_urls,d1_databases,r2_buckets,services,vars:{MEDIA_BASE_URL:.vars.MEDIA_BASE_URL,R2_ACCOUNT_ID:.vars.R2_ACCOUNT_ID,R2_BUCKET:.vars.R2_BUCKET},routes}' localDocs/wrangler.production.json |
  gh secret set WORKER_BINDINGS_JSON --env cloudflare-production
```

发布后工作流访问首页、后台、健康接口和契约。若上传后验收失败，先核实当前流量版本，工作流不会自动回退。需要回退时通过 Cloudflare 的 Deployments 选择已验证的兼容版本，再修复主分支。数据库和对象内容不会随代码回退。

## 生产配置

本机 [wrangler.jsonc](../../apps/server/wrangler.jsonc) 继续使用模拟 D1 和双桶，不直接部署。本机专属配置为仓库根目录 `localDocs/wrangler.production.json`。该文件由 Git 忽略，换机需按实际资源重建。以本地配置为基础调整以下字段。

| 字段 | 生产取值 |
| --- | --- |
| `account_id`、`name`、`services` | 目标账号和 Worker，`WORKER_SELF_REFERENCE` 指向自身 |
| `main`、`assets` | 路径相对本机配置文件，分别为 `../apps/server/.open-next/worker.js`、`../apps/server/.open-next/assets`，资产绑定 `ASSETS` |
| `routes` | 业务主机名，`custom_domain: true`。关闭 `workers_dev` 和 `preview_urls`。访客网站 `/`，后台 `/admin`，客户端 `/api/v1` |
| `d1_databases` | 绑定 `DB`，填真实数据库名与 ID，`migrations_dir` 为 `../apps/server/db/migrations` |
| `r2_buckets` | 仅绑定 `MEDIA`，指向启用路径限制的单桶 |
| `vars` | `R2_BUCKET` 与绑定的桶名一致，`R2_ACCOUNT_ID` 为桶所属账号，`MEDIA_BASE_URL` 为对应 CDN 的 HTTPS 根地址 |

先按[操作指南](操作指南.md)核对 WAF、R2 和签名权限，再启用 CDN。用 Worker Secrets 设置随机 `ADMIN_PASSWORD`（至少 16 位）、仅限目标桶的只读 `R2_ACCESS_KEY_ID`、`R2_SECRET_ACCESS_KEY`。网页写入走绑定。仅在需要 CLI 发布时单独设置 `PUBLISH_TOKEN`。不设置 `DATABASE_URL`。不要把凭据写入配置或文档。

以下命令仅用于独立的 [D1 迁移](../../apps/server/db/README.md)和本地构建预演。迁移会修改线上数据，仅在已确认目标、权限和备份后执行。常规代码发布走[自动部署](#自动部署)。

首次发布系统配置前，先备份对应环境的 D1，依次补齐 [0005](../../apps/server/db/migrations/0005_customer_support.sql) 和 [0006](../../apps/server/db/migrations/0006_system_config.sql)。升级期间暂停修改开关。发布后分别用 `GET /api/v1/config?platform=web` 和 `?platform=macos` 核对 `customer_support.enabled` 与升级前的开关一致，再检查兼容接口 `GET /api/v1/support`。缺表时新客户端首次读取失败，入口隐藏。

```sh
pnpm --dir apps/server exec wrangler d1 migrations list DB --remote --config ../../localDocs/wrangler.production.json
pnpm --dir apps/server exec wrangler d1 migrations apply DB --remote --config ../../localDocs/wrangler.production.json
pnpm build:cloudflare
pnpm --dir apps/server exec wrangler deploy --dry-run --config ../../localDocs/wrangler.production.json
```

用项目的构建命令确保 OpenAPI 契约复制到 ASSETS。上线检查包含管理员登录、匿名访问拒绝、数据库读取、`/openapi.yaml` 内容、预览缓存、签名下载和过期拒绝。生产禁用模拟桶路由。

## 可选的 Agent 管理入口

[后台管理 CLI](../../docs/API接口/Agent后台管理.md) 需要部署含 `/api/v1/agent/` 的版本。按环境设置独立的 Worker Secrets `AGENT_ADMIN_TOKEN` 和 `AGENT_ADMIN_SCOPES`，后者留空时只读。令牌不写入构建配置或 GitHub 工作流。通过已授权的凭据渠道向 CLI 提供同一令牌。Worker 使用已有的 R2 绑定写入，不给 Agent 发放 R2 密钥。启用后先调用 `pnpm -s admin stats --env prod`，核对目标和权限。撤销时移除令牌。

## 在 macOS 复制生产后台密码

在已保存生产密码的 Mac 上执行以下命令，从登录钥匙串复制密码，粘贴到正式站点的 `/admin` 登录页。命令不会在终端显示密码。

```sh
security find-generic-password -s YunYuWallpaper-Production-Admin -w | tr -d '\n' | pbcopy
```

登录后可用 `pbcopy < /dev/null` 清空剪贴板。若钥匙串中没有该条目，先确认当前 Mac 用户和凭据存储位置。
