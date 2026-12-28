# 云屿壁纸 · YunYu Wallpaper Server

Next.js 提供[图库 API](../../packages/api-contracts/openapi.yaml)。Cloudflare Workers 使用 D1 与 R2 绑定，Docker 使用 PostgreSQL 与 R2 S3 接口。两端共用 [V1 SQL](db/README.md)。服务启动和构建均不执行迁移。当前提供接口和[发布命令](../../tools/publish/README.md)，无管理页面。

## 本地运行

从仓库根目录使用 Node.js 24、pnpm 10.20.0 和 ffprobe。首次在空白本地环境执行以下命令。如已有数据，先确认并备份自己的本地 Wrangler 状态。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm --filter @wallpaper/server exec wrangler d1 migrations apply DB --local
export PUBLISH_TOKEN="$(openssl rand -hex 32)"
pnpm dev:server
```

保持令牌仅在开发环境使用。也可以将令牌放到未跟踪的 `apps/server/.env.local`，在另一终端用 `node --env-file=apps/server/.env.local tools/publish/index.mjs /绝对路径/清单.json --local` 读取同一配置。发布前参阅[清单示例与覆盖规则](../../tools/publish/README.md)。如需隔离测试，迁移时传 `--persist-to /绝对路径/state`，服务和发布命令均设置 `WALLPAPER_LOCAL_STATE=/绝对路径/state/v3`。

```sh
curl -fsS http://localhost:3000/api/v1/health
curl -fsS 'http://localhost:3000/api/v1/wallpapers?target=desktop&limit=20'
curl -fsS 'http://localhost:3000/api/v1/wallpapers/green-hills?target=desktop'
```

列表按发布时间、ID 倒序排列。继续翻页时保留 `target` 和可选的分类 `category`，把上页的 `next_cursor` 作为 `cursor` 传入，值为 null 时结束。客户端从详情的 `assets` 选择规格并直接访问 `url`。仅开发模式有模拟公开桶的下载路由。

## 验证与部署

| 命令 | 用途 |
| --- | --- |
| `pnpm check:server` | 生成路由类型并检查 TypeScript |
| `pnpm test:server` | 用独立内存库验证 V1 发布、分页、回滚和可见性 |
| `pnpm build:server` | 构建 Node.js standalone 服务 |
| `pnpm --filter @wallpaper/server start` | 启动已构建的服务，图库需要 PostgreSQL 和分发域名 |
| `pnpm build:cloudflare` | 使用 OpenNext 构建 Workers 产物 |

参考[环境变量样例](.env.example)、[Docker 配置](../../deploy/docker/README.md)和 [Workers 配置](../../deploy/cloudflare/README.md)。仅把公开桶绑定到 `MEDIA_BASE_URL`，私有桶禁止公开访问。未设置发布令牌时写入口关闭。健康检查只确认服务进程存活。
